import https from 'https';
import crypto from 'crypto';
import { WebSocketServer, WebSocket } from 'ws';
import * as db from './db';
import { getOrCreateCertificate } from './cert';
import { pairingManager } from './pairing';
import { secretManager } from './secrets';
import { transferManager } from './transfers';
import { PING_INTERVAL_MS, PING_TIMEOUT_MS, DEFAULT_PORT, WS_CLOSE_CODE_UNPAIRED } from '../shared/constants';
import {
  ProtocolMessage,
  PairRequestMessage,
  AuthHelloMessage,
  AuthResponseMessage,
  DeviceUnpairMessage,
  PendingPairRequest,
} from '../shared/types';

interface AuthenticatedClient {
  ws: WebSocket;
  deviceId?: string;
  deviceName?: string;
  isAuthenticated: boolean;
  pendingDeviceId?: string;
  pendingDeviceName?: string;
  isAlive: boolean;
  authNonce?: string;
  authChallenge?: string;
  isUnpairing?: boolean;
  isReplacing?: boolean;
}

export class SyncBoardServer {
  private httpsServer: https.Server | null = null;
  private wss: WebSocketServer | null = null;
  private clients: Map<WebSocket, AuthenticatedClient> = new Map();
  private pendingPairRequests: Map<string, {
    request: PendingPairRequest;
    ws: WebSocket;
    resolve: (accept: boolean) => void;
  }> = new Map();
  private pendingAcks: Map<string, { timeout: NodeJS.Timeout }> = new Map();
  private heartbeatInterval: NodeJS.Timeout | null = null;
  private onEventCallback: ((event: string, data: any) => void) | null = null;

  constructor() {
    transferManager.setEventCallback((event, data) => this.emit(event, data));
  }

  setEventCallback(cb: (event: string, data: any) => void) {
    this.onEventCallback = cb;
  }

  private emit(event: string, data: any) {
    if (this.onEventCallback) {
      this.onEventCallback(event, data);
    }
  }

  async start(customPort?: number): Promise<{ port: number; certFingerprint: string }> {
    if (this.httpsServer) {
      await this.stop();
    }

    const certInfo = await getOrCreateCertificate();
    const port = customPort || parseInt(db.getSetting('serverPort', String(DEFAULT_PORT)) || String(DEFAULT_PORT), 10);

    return new Promise((resolve, reject) => {
      this.httpsServer = https.createServer(
        {
          cert: certInfo.cert,
          key: certInfo.key,
          // Trust is established via fingerprint pinning at application level
          requestCert: false,
          rejectUnauthorized: false,
        },
        (_req, res) => {
          res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end('SyncBoard TLS Server Aktif.\n');
        }
      );

      this.wss = new WebSocketServer({ server: this.httpsServer });

      this.wss.on('connection', (ws: WebSocket, req) => {
        this.handleNewConnection(ws, req);
      });

      this.httpsServer.listen(port, '0.0.0.0', () => {
        console.log(`[SyncBoard Server] Listening on WSS port ${port}`);
        this.startHeartbeat();
        resolve({ port, certFingerprint: certInfo.fingerprint });
      });

      this.httpsServer.on('error', (err) => {
        console.error('[SyncBoard Server] Server error:', err);
        reject(err);
      });
    });
  }

  async stop(): Promise<void> {
    if (this.heartbeatInterval) {
      clearInterval(this.heartbeatInterval);
      this.heartbeatInterval = null;
    }

    // Close all active client connections
    for (const [ws, client] of this.clients.entries()) {
      transferManager.cleanupForClient(ws, client.deviceId);
      try {
        ws.close(1001, 'Server Berhenti');
      } catch {}
    }
    this.clients.clear();
    this.pendingPairRequests.clear();

    if (this.wss) {
      this.wss.close();
      this.wss = null;
    }

    if (this.httpsServer) {
      return new Promise((resolve) => {
        this.httpsServer!.close(() => {
          this.httpsServer = null;
          console.log('[SyncBoard Server] Server stopped cleanly.');
          resolve();
        });
      });
    }
  }

  private handleNewConnection(ws: WebSocket, req: any) {
    const clientIp = req.socket.remoteAddress;
    console.log(`[SyncBoard Server] New incoming connection from ${clientIp}`);

    const clientState: AuthenticatedClient = {
      ws,
      isAlive: true,
      isAuthenticated: false,
    };
    this.clients.set(ws, clientState);

    ws.on('pong', () => {
      clientState.isAlive = true;
    });

    ws.on('message', (data: any, isBinary: boolean) => {
      if (isBinary) {
        this.handleBinaryMessage(clientState, Buffer.from(data as any));
      } else {
        try {
          const msg = JSON.parse(data.toString('utf8')) as ProtocolMessage;
          this.handleTextMessage(clientState, msg);
        } catch (err: any) {
          console.error('[SyncBoard Server] Error parsing JSON text frame:', err.message);
        }
      }
    });

    ws.on('close', (code, reason) => {
      console.log(`[SyncBoard Server] Connection closed (${code}): ${reason.toString()}`);
      this.clients.delete(ws);

      if (clientState.isReplacing || clientState.isUnpairing) {
        return;
      }

      if (
        code === WS_CLOSE_CODE_UNPAIRED &&
        clientState.isAuthenticated &&
        clientState.deviceId
      ) {
        const reasonStr = reason ? reason.toString() : '';
        this.disconnectAndUnpair(clientState.deviceId, {
          notifyPeer: false,
          reason: reasonStr || 'Diputuskan oleh ponsel',
        });
        return;
      }

      transferManager.cleanupForClient(ws, clientState.deviceId);
      if (clientState.isAuthenticated && clientState.deviceId) {
        db.updateDeviceLastSeen(clientState.deviceId);
        const dev = db.getDevice(clientState.deviceId);
        if (dev) {
          db.upsertDevice({ ...dev, status: 'paired' });
        }
        this.broadcastDeviceStatus();
      }
    });

    ws.on('error', (err) => {
      console.warn('[SyncBoard Server] Client socket error:', err.message);
    });
  }

  private hasPairedOrConnectedDevice(): boolean {
    return db.getDevices().length > 0 || this.getConnectedDeviceCount() > 0;
  }

  private requireAuthenticated(client: AuthenticatedClient): boolean {
    if (!client.isAuthenticated || !client.deviceId) {
      client.ws.close(4401, 'Unauthorized');
      return false;
    }
    return true;
  }

  private handleTextMessage(client: AuthenticatedClient, msg: ProtocolMessage) {
    switch (msg.type) {
      case 'ping':
        client.isAlive = true;
        this.sendJson(client.ws, { type: 'pong' });
        break;

      case 'pong':
        client.isAlive = true;
        break;

      case 'pair.request':
        this.handlePairRequest(client, msg);
        break;

      case 'auth.hello':
        this.handleAuthHello(client, msg);
        break;

      case 'auth.response':
        this.handleAuthResponse(client, msg);
        break;

      case 'text.send':
        if (!this.requireAuthenticated(client)) return;
        this.handleIncomingTextSend(client, msg);
        break;

      case 'text.ack':
        if (!this.requireAuthenticated(client)) return;
        this.handleIncomingTextAck(client, msg);
        break;

      case 'file.offer':
        if (!this.requireAuthenticated(client)) return;
        transferManager.handleIncomingOffer(client.ws, client.deviceId!, msg as any);
        break;

      case 'file.accept':
        if (!this.requireAuthenticated(client)) return;
        transferManager.handleFileAccept(client.ws, msg as any);
        break;

      case 'file.reject':
        if (!this.requireAuthenticated(client)) return;
        transferManager.handleFileReject(client.ws, msg as any);
        break;

      case 'file.progress':
        if (!this.requireAuthenticated(client)) return;
        transferManager.handleFileProgress(client.ws, msg as any);
        break;

      case 'file.done':
        if (!this.requireAuthenticated(client)) return;
        transferManager.handleFileDone(client.ws, msg as any);
        break;

      case 'transfer.cancel':
        if (!this.requireAuthenticated(client)) return;
        transferManager.handleRemoteCancel(client.ws, msg as any);
        break;

      case 'device.unpair':
        if (!this.requireAuthenticated(client)) return;
        this.disconnectAndUnpair(client.deviceId, {
          notifyPeer: false,
          reason: (msg as DeviceUnpairMessage).reason || 'Diputuskan oleh ponsel',
        });
        break;

      default:
        console.log(`[SyncBoard Server] Received message type: ${msg.type}`);
        break;
    }
  }

  // --- Pairing Flow ---
  private async handlePairRequest(client: AuthenticatedClient, msg: PairRequestMessage) {
    const { deviceId, deviceName, pairToken, clientSecret } = msg;

    if (this.hasPairedOrConnectedDevice()) {
      pairingManager.invalidateAllTokens();
      this.sendJson(client.ws, {
        type: 'pair.response',
        ok: false,
        reason: 'Perangkat lain sudah terhubung. Kode QR sudah tidak valid.',
      });
      client.ws.close(4403, 'Single-device limit reached');
      return;
    }

    if (!deviceId || !pairToken || !clientSecret) {
      this.sendJson(client.ws, {
        type: 'pair.response',
        ok: false,
        reason: 'Parameter permintaan pemasangan tidak lengkap',
      });
      client.ws.close(4400, 'Bad pair request');
      return;
    }

    // 1. Validate pairToken (single-use & expiration check)
    const tokenValidation = pairingManager.validateToken(pairToken);
    if (!tokenValidation.valid) {
      console.warn(`[SyncBoard Pairing] Rejected token: ${tokenValidation.reason}`);
      this.sendJson(client.ws, {
        type: 'pair.response',
        ok: false,
        reason: tokenValidation.reason,
      });
      client.ws.close(4403, tokenValidation.reason);
      return;
    }

    // 2. Derive identical 6-digit verification code: "482-915"
    const verificationCode = pairingManager.getVerificationCode(pairToken, deviceId);
    const requestId = crypto.randomUUID();

    const pendingReq: PendingPairRequest = {
      requestId,
      deviceId,
      deviceName: deviceName || 'Ponsel Android',
      verificationCode,
      pairToken,
      clientSecret,
      receivedAt: Date.now(),
    };

    console.log(
      `[SyncBoard Pairing] Pair request from "${deviceName}" (${deviceId}). Verification Code: ${verificationCode}`
    );

    // 3. Emit event to Desktop UI modal
    this.emit('event:pair-request', pendingReq);

    // 4. Store pending promise waiting for user to click "Izinkan" or "Tolak"
    this.pendingPairRequests.set(requestId, {
      request: pendingReq,
      ws: client.ws,
      resolve: async (accepted: boolean) => {
        if (accepted) {
          if (this.hasPairedOrConnectedDevice()) {
            pairingManager.invalidateAllTokens();
            this.sendJson(client.ws, {
              type: 'pair.response',
              ok: false,
              reason: 'Perangkat lain sudah terhubung. Kode QR sudah tidak valid.',
            });
            client.ws.close(4403, 'Single-device limit reached');
            return;
          }

          // Invalidate all outstanding QR tokens & reject other pending pair requests
          pairingManager.invalidateAllTokens();
          for (const [otherReqId, otherEntry] of this.pendingPairRequests.entries()) {
            if (otherReqId !== requestId) {
              this.pendingPairRequests.delete(otherReqId);
              this.sendJson(otherEntry.ws, {
                type: 'pair.response',
                ok: false,
                reason: 'Perangkat lain sudah terhubung. Kode QR sudah tidak valid.',
              });
              try {
                otherEntry.ws.close(4403, 'Single-device limit reached');
              } catch {}
            }
          }

          // Ensure strict 1-device row in SQLite
          db.clearAllDevices();

          // Save client secret securely in OS Secure Storage
          secretManager.setDeviceSecret(deviceId, clientSecret);

          // Save device to SQLite database (without raw secret)
          const certInfo = await getOrCreateCertificate();
          db.upsertDevice({
            id: deviceId,
            name: deviceName || 'Ponsel Android',
            certFingerprint: certInfo.fingerprint,
            pairedAt: Date.now(),
            lastSeenAt: Date.now(),
            status: 'connected',
          });

          client.deviceId = deviceId;
          client.deviceName = deviceName || 'Ponsel Android';
          client.isAuthenticated = true;

          this.sendJson(client.ws, {
            type: 'pair.response',
            ok: true,
          });

          console.log(`[SyncBoard Pairing] Successfully paired with ${deviceName}!`);
          this.broadcastDeviceStatus();
        } else {
          this.sendJson(client.ws, {
            type: 'pair.response',
            ok: false,
            reason: 'Ditolak oleh pengguna desktop',
          });
          client.ws.close(4403, 'Pairing rejected by user');
          console.log(`[SyncBoard Pairing] User rejected pairing for ${deviceName}.`);
        }
      },
    });
  }

  // Called when desktop user clicks "Izinkan" or "Tolak" in UI
  respondPairRequest(requestId: string, accept: boolean): boolean {
    const entry = this.pendingPairRequests.get(requestId);
    if (!entry) return false;

    this.pendingPairRequests.delete(requestId);
    entry.resolve(accept);
    return true;
  }

  // --- Reconnect & Auth Challenge-Response Flow ---
  private handleAuthHello(client: AuthenticatedClient, msg: AuthHelloMessage) {
    const { deviceId, nonce } = msg;

    if (!deviceId || !nonce) {
      client.ws.close(4400, 'Parameter auth.hello tidak lengkap');
      return;
    }

    // Check if device is in trusted devices database
    const device = db.getDevice(deviceId);
    if (!device || device.status === 'revoked') {
      console.warn(`[SyncBoard Auth] Rejected unknown or revoked device: ${deviceId}`);
      this.sendJson(client.ws, {
        type: 'auth.revoked',
        reason: 'Perangkat tidak dikenal atau telah diputuskan oleh desktop',
      });
      client.ws.close(4401, 'Perangkat tidak dikenal atau telah dicabut');
      return;
    }

    // Check if secret exists in secure storage
    const storedSecret = secretManager.getDeviceSecret(deviceId);
    if (!storedSecret) {
      console.warn(`[SyncBoard Auth] No secure secret found for device: ${deviceId}`);
      this.sendJson(client.ws, {
        type: 'auth.revoked',
        reason: 'Kunci rahasia perangkat telah dihapus oleh desktop',
      });
      client.ws.close(4401, 'Kunci rahasia perangkat tidak ditemukan di penyimpanan aman');
      return;
    }

    // Generate random 32-byte challenge (do NOT mark authenticated yet!)
    const challenge = crypto.randomBytes(32).toString('hex');
    client.pendingDeviceId = deviceId;
    client.pendingDeviceName = device.name;
    client.authNonce = nonce;
    client.authChallenge = challenge;

    // Reply with challenge
    this.sendJson(client.ws, {
      type: 'auth.challenge',
      challenge,
    });
  }

  private handleAuthResponse(client: AuthenticatedClient, msg: AuthResponseMessage) {
    const { signature } = msg;
    const targetDeviceId = client.pendingDeviceId;

    if (!targetDeviceId || !client.authNonce || !client.authChallenge) {
      client.ws.close(4401, 'Sesi autentikasi tidak valid');
      return;
    }

    const storedSecret = secretManager.getDeviceSecret(targetDeviceId);
    if (!storedSecret) {
      this.sendJson(client.ws, {
        type: 'auth.revoked',
        reason: 'Kunci rahasia perangkat telah dihapus',
      });
      client.ws.close(4401, 'Kunci rahasia tidak ditemukan');
      return;
    }

    // Expected signature: HMAC-SHA256(clientSecret, challenge + nonce)
    const dataToSign = `${client.authChallenge}${client.authNonce}`;
    const expectedSignature = crypto
      .createHmac('sha256', storedSecret)
      .update(dataToSign, 'utf8')
      .digest('hex');

    // Timing-safe comparison to prevent side-channel timing attacks
    const sigBuffer = Buffer.from(signature || '', 'hex');
    const expectedBuffer = Buffer.from(expectedSignature, 'hex');

    const isValid =
      sigBuffer.length === expectedBuffer.length &&
      crypto.timingSafeEqual(sigBuffer, expectedBuffer);

    if (!isValid) {
      console.warn(`[SyncBoard Auth] Invalid HMAC signature from ${targetDeviceId}!`);
      client.ws.close(4401, 'Tanda tangan autentikasi HMAC tidak cocok');
      return;
    }

    // Replace any stale authenticated socket for the same deviceId
    for (const [oldWs, oldClient] of Array.from(this.clients.entries())) {
      if (oldWs !== client.ws && oldClient.deviceId === targetDeviceId) {
        oldClient.isReplacing = true;
        this.clients.delete(oldWs);
        transferManager.cleanupForClient(oldWs, oldClient.deviceId);
        try {
          oldWs.close(1000, 'Digantikan koneksi baru');
        } catch {}
      }
    }

    client.deviceId = targetDeviceId;
    client.deviceName = client.pendingDeviceName || 'Ponsel Android';
    client.isAuthenticated = true;
    client.pendingDeviceId = undefined;
    client.pendingDeviceName = undefined;
    client.authNonce = undefined;
    client.authChallenge = undefined;

    pairingManager.invalidateAllTokens();

    // Autentikasi Berhasil!
    console.log(`[SyncBoard Auth] Device "${client.deviceName}" (${client.deviceId}) authenticated successfully!`);

    db.updateDeviceLastSeen(client.deviceId);
    db.upsertDevice({
      id: client.deviceId,
      name: client.deviceName || 'Ponsel Android',
      certFingerprint: db.getDevice(client.deviceId)?.certFingerprint || '',
      status: 'connected',
    });

    const desktopDeviceId = db.getSetting('deviceId') || '';
    const desktopDeviceName = db.getSetting('deviceName') || 'SyncBoard Desktop';

    this.sendJson(client.ws, {
      type: 'auth.ok',
      deviceId: desktopDeviceId,
      deviceName: desktopDeviceName,
    });

    this.broadcastDeviceStatus();
  }

  // --- M3: Text & Link Send/Receive/Ack Flow ---
  private handleIncomingTextSend(client: AuthenticatedClient, msg: any) {
    const { id, kind, body, ts } = msg;

    if (!id || typeof body !== 'string') {
      console.warn('[SyncBoard Text] Malformed text.send message');
      return;
    }

    if (!client.deviceId) {
      console.warn('[SyncBoard Text] Received text.send from unauthenticated client');
      client.ws.close(4401, 'Unauthorized');
      return;
    }

    // CRITICAL: Text received must be byte-identical to text sent (UTF-8, no trimming)
    const effectiveKind = kind === 'link' ? 'link' : 'text';
    const transfer = db.addTransfer({
      id,
      deviceId: client.deviceId,
      direction: 'incoming',
      kind: effectiveKind,
      textBody: body,
      status: 'Selesai',
      createdAt: ts || Date.now(),
    });

    // Send immediate acknowledgment frame
    this.sendJson(client.ws, {
      type: 'text.ack',
      id,
    });

    // Emit event to renderer
    this.emit('event:transfer-update', transfer);
    console.log(`[SyncBoard Text] Received text (${body.length} chars) from ${client.deviceName || client.deviceId}`);
  }

  private handleIncomingTextAck(_client: AuthenticatedClient, msg: any) {
    const { id } = msg;
    if (!id) return;

    const pending = this.pendingAcks.get(id);
    if (pending) {
      clearTimeout(pending.timeout);
      this.pendingAcks.delete(id);
    }

    const transfer = db.updateTransfer(id, { status: 'Selesai' });
    if (transfer) {
      this.emit('event:transfer-update', transfer);
      console.log(`[SyncBoard Text] Acknowledged text send: ${id}`);
    }
  }

  async sendTextMessage(targetDeviceId?: string, text?: string, kind: 'text' | 'link' = 'text') {
    if (typeof text !== 'string' || !text.length) {
      throw new Error('Teks pesan tidak boleh kosong');
    }

    const devices = db.getDevices();
    const devId = targetDeviceId || (devices.length > 0 ? devices[0].id : null);
    if (!devId) {
      throw new Error('Belum ada perangkat yang terpasang');
    }

    let targetWs: WebSocket | null = null;
    for (const [ws, client] of this.clients.entries()) {
      if (client.isAuthenticated && client.deviceId === devId) {
        targetWs = ws;
        break;
      }
    }

    const id = crypto.randomUUID();
    const ts = Date.now();
    const effectiveKind = kind === 'link' ? 'link' : 'text';

    if (!targetWs || targetWs.readyState !== WebSocket.OPEN) {
      const transfer = db.addTransfer({
        id,
        deviceId: devId,
        direction: 'outgoing',
        kind: effectiveKind,
        textBody: text,
        status: 'Gagal',
        createdAt: ts,
      });
      this.emit('event:transfer-update', transfer);
      throw new Error('Perangkat target sedang tidak terhubung via Wi-Fi');
    }

    const transfer = db.addTransfer({
      id,
      deviceId: devId,
      direction: 'outgoing',
      kind: effectiveKind,
      textBody: text,
      status: 'Mengirim',
      createdAt: ts,
    });
    this.emit('event:transfer-update', transfer);

    this.sendJson(targetWs, {
      type: 'text.send',
      id,
      kind: effectiveKind,
      body: text,
      ts,
    });

    const timeout = setTimeout(() => {
      this.pendingAcks.delete(id);
      const failed = db.updateTransfer(id, { status: 'Gagal' });
      if (failed) this.emit('event:transfer-update', failed);
      console.warn(`[SyncBoard Text] ACK timeout for message ${id}`);
    }, 10000);

    this.pendingAcks.set(id, { timeout });
    return transfer;
  }

  async retryTransfer(id: string) {
    const transfer = db.getTransfer(id);
    if (!transfer) throw new Error('Transfer tidak ditemukan');

    if (transfer.kind === 'text' || transfer.kind === 'link') {
      return this.sendTextMessage(transfer.deviceId, transfer.textBody || '', transfer.kind);
    }

    if ((transfer.kind === 'file' || transfer.kind === 'photo') && transfer.direction === 'outgoing') {
      if (transfer.savedPath) {
        return await this.sendFile(transfer.savedPath, transfer.deviceId);
      }
    }
    return transfer;
  }

  async sendFile(filePath: string, targetDeviceId?: string): Promise<string> {
    let targetClient: AuthenticatedClient | undefined;
    if (targetDeviceId) {
      for (const client of this.clients.values()) {
        if (client.isAuthenticated && client.deviceId === targetDeviceId) {
          targetClient = client;
          break;
        }
      }
    } else {
      // Pick first authenticated client
      for (const client of this.clients.values()) {
        if (client.isAuthenticated && client.deviceId) {
          targetClient = client;
          break;
        }
      }
    }

    if (!targetClient || !targetClient.deviceId) {
      throw new Error('Tidak ada perangkat ponsel yang terhubung saat ini');
    }

    return await transferManager.startSendFile(targetClient.ws, targetClient.deviceId, filePath);
  }

  cancelTransfer(id: string): boolean {
    return transferManager.cancelTransfer(id);
  }

  respondFileOffer(offerId: string, accept: boolean): boolean {
    return transferManager.respondPendingOffer(offerId, accept);
  }

  private handleBinaryMessage(client: AuthenticatedClient, buffer: Buffer) {
    if (!this.requireAuthenticated(client)) return;
    transferManager.handleBinaryChunk(buffer);
  }

  private sendJson(ws: WebSocket, payload: any) {
    if (ws.readyState === WebSocket.OPEN) {
      ws.send(JSON.stringify(payload));
    }
  }

  // --- Device Management Actions (1-to-1 Bi-directional Unpair + Full History Wipe) ---
  disconnectAndUnpair(
    deviceId?: string,
    options: { notifyPeer?: boolean; reason?: string } = {}
  ): boolean {
    const notifyPeer = options.notifyPeer !== undefined ? options.notifyPeer : true;
    const reason = options.reason || 'Diputuskan oleh desktop';

    // Reject & clear any pending pair requests and QR tokens
    pairingManager.invalidateAllTokens();
    for (const [reqId, entry] of this.pendingPairRequests.entries()) {
      this.pendingPairRequests.delete(reqId);
      try {
        this.sendJson(entry.ws, {
          type: 'pair.response',
          ok: false,
          reason: 'Sesi pemasangan dibatalkan',
        });
        entry.ws.close(4403, 'Pairing cancelled');
      } catch {}
    }

    // Clear pending text ACKs
    for (const pending of this.pendingAcks.values()) {
      clearTimeout(pending.timeout);
    }
    this.pendingAcks.clear();

    const targetIds = new Set<string>();
    for (const d of db.getDevices()) {
      if (d?.id) targetIds.add(d.id);
    }
    if (deviceId) targetIds.add(deviceId);

    let hadActiveClient = false;
    for (const [ws, client] of Array.from(this.clients.entries())) {
      const matches = deviceId ? client.deviceId === deviceId : Boolean(client.deviceId);
      if (matches || (client.isAuthenticated && client.deviceId && targetIds.has(client.deviceId))) {
        hadActiveClient = true;
        client.isUnpairing = true;
        if (client.deviceId) targetIds.add(client.deviceId);
        transferManager.cleanupForClient(ws, client.deviceId);
        this.clients.delete(ws);

        if (notifyPeer && ws.readyState === WebSocket.OPEN) {
          let closed = false;
          const finishClose = () => {
            if (closed) return;
            closed = true;
            try {
              if (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CLOSING) {
                ws.close(WS_CLOSE_CODE_UNPAIRED, reason);
              }
            } catch {}
          };
          try {
            ws.send(JSON.stringify({ type: 'device.unpair', reason }), () => {
              finishClose();
            });
            setTimeout(finishClose, 150);
          } catch {
            finishClose();
          }
        } else {
          try {
            if (ws.readyState === WebSocket.OPEN) {
              ws.close(WS_CLOSE_CODE_UNPAIRED, reason);
            }
          } catch {}
        }
      }
    }

    for (const id of targetIds) {
      secretManager.removeDeviceSecret(id);
    }

    const hadDbDevice = db.clearAllDevices();
    db.clearAllTransfers();

    this.broadcastDeviceStatus();
    this.emit('event:transfers-cleared', { reason });
    return hadActiveClient || hadDbDevice;
  }

  disconnectDevice(deviceId: string): boolean {
    return this.disconnectAndUnpair(deviceId, {
      notifyPeer: true,
      reason: 'Diputuskan oleh pengguna desktop',
    });
  }

  removeDevice(deviceId: string): boolean {
    return this.disconnectAndUnpair(deviceId, {
      notifyPeer: true,
      reason: 'Pasangan dihapus oleh pengguna desktop',
    });
  }

  broadcastDeviceStatus() {
    const devices = db.getDevices();
    // Update connected status based on active authenticated clients
    const activeDeviceIds = new Set<string>();
    for (const client of this.clients.values()) {
      if (client.isAuthenticated && client.deviceId) activeDeviceIds.add(client.deviceId);
    }

    const updated = devices.map((d) => ({
      ...d,
      status: activeDeviceIds.has(d.id) ? ('connected' as const) : ('paired' as const),
    }));

    this.emit('event:device-status', updated);
  }

  // --- Heartbeat Ping/Pong ---
  private startHeartbeat() {
    if (this.heartbeatInterval) clearInterval(this.heartbeatInterval);

    this.heartbeatInterval = setInterval(() => {
      for (const [ws, client] of this.clients.entries()) {
        if (!client.isAlive) {
          console.log('[SyncBoard Heartbeat] Terminating inactive dead connection');
          ws.terminate();
          this.clients.delete(ws);
          continue;
        }

        // Send ping every 15 seconds
        client.isAlive = false;
        this.sendJson(ws, { type: 'ping' });
      }
    }, PING_INTERVAL_MS);
  }

  getConnectedDeviceCount(): number {
    let count = 0;
    for (const client of this.clients.values()) {
      if (client.isAuthenticated && client.deviceId) count++;
    }
    return count;
  }
}

export const syncBoardServer = new SyncBoardServer();
