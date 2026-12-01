import net from 'net';
import fs from 'fs';
import path from 'path';
import os from 'os';
import type { BrowserWindow } from 'electron';

let defaultElectronApi: any = null;
if (process.versions && process.versions.electron) {
  try {
    defaultElectronApi = require('electron');
  } catch {
    defaultElectronApi = null;
  }
}

const ALLOWED_SETTINGS_KEYS = new Set([
  'theme',
  'islandEnabled',
  'confirmBeforeReceive',
  'historyMode',
  'retentionHours',
]);

export function getDefaultSocketPath(): string {
  if (process.env.SYNCBOARD_ISLAND_SOCKET) {
    return process.env.SYNCBOARD_ISLAND_SOCKET;
  }
  const runtimeDir = process.env.XDG_RUNTIME_DIR || os.tmpdir();
  return path.join(runtimeDir, 'syncboard-island.sock');
}

export function isSafeExternalUrl(rawUrl: unknown): rawUrl is string {
  if (typeof rawUrl !== 'string' || !rawUrl.trim()) return false;
  try {
    const parsed = new URL(rawUrl);
    return parsed.protocol === 'http:' || parsed.protocol === 'https:';
  } catch {
    return false;
  }
}

export interface BridgeStartOptions {
  socketPath?: string;
  db?: any;
  syncBoardServer?: any;
  electronApi?: any;
}

export class GnomeIslandBridge {
  private server: net.Server | null = null;
  private socketPath: string | null = null;
  private clients: Set<net.Socket> = new Set();
  private getMainWindow: (() => BrowserWindow | null) | null = null;
  private deps: { db: any; syncBoardServer: any; electronApi: any } | null = null;

  private _getDeps() {
    if (this.deps) return this.deps;
    const db = require('./db');
    const { syncBoardServer } = require('./server');
    return {
      db,
      syncBoardServer,
      electronApi: defaultElectronApi,
    };
  }

  start(getMainWindow: () => BrowserWindow | null, options: BridgeStartOptions = {}): string | null {
    if (this.server) {
      return this.socketPath;
    }

    this.getMainWindow = typeof getMainWindow === 'function' ? getMainWindow : () => null;
    if (options.db || options.syncBoardServer || options.electronApi) {
      const defaultDb = options.db || require('./db');
      const defaultServer = options.syncBoardServer || require('./server').syncBoardServer;
      this.deps = {
        db: defaultDb,
        syncBoardServer: defaultServer,
        electronApi: options.electronApi !== undefined ? options.electronApi : defaultElectronApi,
      };
    } else {
      this.deps = null;
    }

    const socketPath = options.socketPath || getDefaultSocketPath();
    this.socketPath = socketPath;

    const parentDir = path.dirname(socketPath);
    if (!fs.existsSync(parentDir)) {
      fs.mkdirSync(parentDir, { recursive: true });
    }

    if (fs.existsSync(socketPath)) {
      try {
        fs.unlinkSync(socketPath);
      } catch (err: any) {
        console.warn('[SyncBoard GnomeBridge] Gagal menghapus socket lama:', err.message);
      }
    }

    this.server = net.createServer((socket) => {
      this._handleConnection(socket);
    });

    this.server.on('error', (err) => {
      console.error('[SyncBoard GnomeBridge] Server socket error:', err.message);
    });

    this.server.listen(socketPath, () => {
      try {
        fs.chmodSync(socketPath, 0o600);
      } catch (err: any) {
        console.warn('[SyncBoard GnomeBridge] Gagal set permission 0600 pada socket:', err.message);
      }
      console.log(`[SyncBoard GnomeBridge] Mendengarkan ekstensi GNOME di ${socketPath}`);
    });

    return socketPath;
  }

  stop(): void {
    for (const socket of this.clients) {
      try {
        socket.destroy();
      } catch {}
    }
    this.clients.clear();

    if (this.server) {
      try {
        this.server.close();
      } catch {}
      this.server = null;
    }

    if (this.socketPath && fs.existsSync(this.socketPath)) {
      try {
        fs.unlinkSync(this.socketPath);
      } catch {}
    }
    this.socketPath = null;
    this.deps = null;
  }

  hasConnectedClients(): boolean {
    return this.clients.size > 0;
  }

  sendTo(socket: net.Socket, payload: any): boolean {
    if (!socket || socket.destroyed || !socket.writable) return false;
    try {
      socket.write(`${JSON.stringify(payload)}\n`);
      return true;
    } catch (err: any) {
      console.warn('[SyncBoard GnomeBridge] Gagal mengirim ke klien:', err.message);
      return false;
    }
  }

  broadcast(payload: any): void {
    if (this.clients.size === 0) return;
    const line = `${JSON.stringify(payload)}\n`;
    for (const socket of this.clients) {
      if (!socket.destroyed && socket.writable) {
        try {
          socket.write(line);
        } catch {}
      }
    }
  }

  buildSnapshot() {
    const { db, syncBoardServer, electronApi } = this._getDeps();
    const enabled = db.getSetting('islandEnabled', 'true') !== 'false';
    const theme = db.getSetting('theme', 'dark') || 'dark';
    const nativeTheme = electronApi && electronApi.nativeTheme;
    const isDark =
      theme === 'dark' || (theme === 'system' && Boolean(nativeTheme && nativeTheme.shouldUseDarkColors));

    const activeDeviceIds = new Set<string>();
    if (syncBoardServer && syncBoardServer.clients && typeof syncBoardServer.clients.values === 'function') {
      for (const client of syncBoardServer.clients.values()) {
        if (client && client.isAuthenticated !== false && client.deviceId) {
          activeDeviceIds.add(client.deviceId);
        }
      }
    }

    const rawDevices = db.getDevices() || [];
    const devices = rawDevices.map((d: any) => ({
      ...d,
      status: activeDeviceIds.size > 0 ? (activeDeviceIds.has(d.id) ? 'connected' : 'paired') : d.status,
    }));

    const transfers = db.getTransfers({ limit: 15 }) || [];

    return {
      type: 'state.snapshot',
      enabled,
      theme,
      isDark,
      devices,
      transfers,
    };
  }

  broadcastTheme(theme: string, isDark: boolean): void {
    const { db } = this._getDeps();
    const enabled = db.getSetting('islandEnabled', 'true') !== 'false';
    this.broadcast({
      type: 'settings.update',
      enabled,
      theme,
      isDark: Boolean(isDark),
    });
  }

  setVisibility(visible: boolean): void {
    this.broadcast({
      type: 'island.visibility',
      visible: Boolean(visible),
    });
  }

  toggle(): void {
    this.broadcast({ type: 'island.toggle' });
  }

  broadcastDevices(devices: any[]): void {
    this.broadcast({
      type: 'devices.update',
      devices: Array.isArray(devices) ? devices : [],
    });
  }

  broadcastTransfers(latest: any = null): void {
    const { db } = this._getDeps();
    const transfers = db.getTransfers({ limit: 15 }) || [];
    this.broadcast({
      type: 'transfers.update',
      transfers,
      latest,
    });
  }

  sendActivity(activity: any): void {
    this.broadcast({
      type: 'activity',
      activity,
    });
  }

  sendActivityUpdate(payload: Record<string, any>): void {
    this.broadcast({
      type: 'activity.update',
      ...payload,
    });
  }

  sendClipboardFlash(): void {
    this.broadcast({ type: 'clipboard.flash' });
  }

  private _handleConnection(socket: net.Socket): void {
    this.clients.add(socket);
    socket.setEncoding('utf8');

    let buffer = '';
    socket.on('data', (chunk: string) => {
      buffer += chunk;
      let newlineIdx = buffer.indexOf('\n');
      while (newlineIdx !== -1) {
        const line = buffer.slice(0, newlineIdx).trim();
        buffer = buffer.slice(newlineIdx + 1);
        if (line.length > 0) {
          try {
            const msg = JSON.parse(line);
            Promise.resolve(this._handleClientAction(socket, msg)).catch((err) => {
              console.error('[SyncBoard GnomeBridge] Error handling action:', err);
            });
          } catch (err: any) {
            console.warn('[SyncBoard GnomeBridge] JSON tidak valid dari ekstensi:', err.message);
          }
        }
        newlineIdx = buffer.indexOf('\n');
      }
    });

    socket.on('close', () => {
      this.clients.delete(socket);
    });

    socket.on('error', () => {
      this.clients.delete(socket);
    });

    try {
      this.sendTo(socket, this.buildSnapshot());
    } catch (err: any) {
      console.error('[SyncBoard GnomeBridge] Gagal mengirim snapshot awal:', err.message);
    }
  }

  private async _handleClientAction(socket: net.Socket, msg: any): Promise<void> {
    if (!msg || typeof msg.action !== 'string') {
      return;
    }

    const { db, syncBoardServer, electronApi } = this._getDeps();
    const mainWin = this.getMainWindow ? this.getMainWindow() : null;

    try {
      switch (msg.action) {
        case 'getSnapshot':
          this.sendTo(socket, this.buildSnapshot());
          break;

        case 'sendText': {
          if (typeof msg.text !== 'string' || msg.text.length === 0) {
            throw new Error('Teks pesan tidak boleh kosong');
          }
          const kind = msg.kind === 'link' ? 'link' : 'text';
          await syncBoardServer.sendTextMessage(msg.deviceId, msg.text, kind);
          this.broadcastTransfers();
          break;
        }

        case 'selectAndSendFiles': {
          if (!electronApi || !electronApi.dialog) {
            throw new Error('Dialog file Electron tidak tersedia');
          }
          const res = await electronApi.dialog.showOpenDialog(
            mainWin && !mainWin.isDestroyed() ? mainWin : undefined,
            {
              title: 'Pilih Berkas untuk Dikirim',
              properties: ['openFile', 'multiSelections'],
            }
          );
          if (!res.canceled && Array.isArray(res.filePaths) && res.filePaths.length > 0) {
            for (const filePath of res.filePaths) {
              await syncBoardServer.sendFile(filePath, msg.deviceId);
            }
          }
          break;
        }

        case 'respondFileOffer':
          if (!msg.offerId) throw new Error('offerId wajib diisi');
          syncBoardServer.respondFileOffer(msg.offerId, Boolean(msg.accept));
          break;

        case 'cancelTransfer':
          if (!msg.id) throw new Error('id transfer wajib diisi');
          syncBoardServer.cancelTransfer(msg.id);
          break;

        case 'disconnectDevice':
          if (!msg.id) throw new Error('id perangkat wajib diisi');
          syncBoardServer.disconnectDevice(msg.id);
          break;

        case 'removeDevice':
          if (!msg.id) throw new Error('id perangkat wajib diisi');
          syncBoardServer.removeDevice(msg.id);
          break;

        case 'saveSetting': {
          if (typeof msg.key !== 'string' || !ALLOWED_SETTINGS_KEYS.has(msg.key)) {
            throw new Error(`Pengaturan tidak diizinkan: ${String(msg.key)}`);
          }
          db.setSetting(msg.key, msg.value);
          if (msg.key === 'theme') {
            const nativeTheme = electronApi && electronApi.nativeTheme;
            const isDark =
              msg.value === 'dark' ||
              (msg.value === 'system' && Boolean(nativeTheme && nativeTheme.shouldUseDarkColors));
            if (mainWin && !mainWin.isDestroyed()) {
              mainWin.setBackgroundColor(isDark ? '#202020' : '#F3F3F3');
            }
            this.broadcastTheme(msg.value, isDark);
          } else if (msg.key === 'islandEnabled') {
            this.setVisibility(msg.value === true || msg.value === 'true');
          }
          if (mainWin && !mainWin.isDestroyed()) {
            mainWin.webContents.send('settings:update', { key: msg.key, value: msg.value });
          }
          break;
        }

        case 'openFolder':
          if (typeof msg.path === 'string' && msg.path && electronApi && electronApi.shell) {
            electronApi.shell.showItemInFolder(msg.path);
          }
          break;

        case 'openExternal':
          if (!isSafeExternalUrl(msg.url)) {
            console.warn('[SyncBoard GnomeBridge] Menolak URL eksternal tidak aman:', msg.url);
            throw new Error('URL harus menggunakan protokol http:// atau https://');
          }
          if (electronApi && electronApi.shell) {
            electronApi.shell.openExternal(msg.url);
          }
          break;

        case 'openMainWindow':
          if (mainWin && !mainWin.isDestroyed()) {
            if (mainWin.isMinimized()) mainWin.restore();
            mainWin.show();
            mainWin.focus();
          }
          break;

        case 'openPairModal':
          if ((db.getDevices() || []).length > 0) {
            throw new Error('Sudah ada perangkat terhubung');
          }
          if (mainWin && !mainWin.isDestroyed()) {
            if (mainWin.isMinimized()) mainWin.restore();
            mainWin.show();
            mainWin.focus();
            mainWin.webContents.send('event:open-pairing-modal');
          }
          break;

        case 'copyToClipboard':
          if (typeof msg.text === 'string' && electronApi && electronApi.clipboard) {
            electronApi.clipboard.writeText(msg.text);
          }
          break;

        default:
          throw new Error(`Aksi tidak dikenal: ${msg.action}`);
      }
    } catch (err: any) {
      this.sendTo(socket, {
        type: 'action.error',
        action: msg.action,
        error: err && err.message ? err.message : String(err),
      });
    }
  }
}

export const gnomeIslandBridge = new GnomeIslandBridge();
