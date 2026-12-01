const fs = require('fs');
const os = require('os');
const path = require('path');
const https = require('https');
const crypto = require('crypto');
const WebSocket = require('ws');

// Isolate test database & secrets in temporary directory before loading modules
const tmpUserData = fs.mkdtempSync(path.join(os.tmpdir(), 'syncboard-m2-test-'));
process.env.SYNCBOARD_USER_DATA = tmpUserData;
process.env.SYNCBOARD_DB_PATH = path.join(tmpUserData, 'syncboard.db');

// Import modules
const db = require('../src/main/db');
const { getOrCreateCertificate } = require('../src/main/cert');
const { pairingManager } = require('../src/main/pairing');
const { secretManager } = require('../src/main/secrets');
const { syncBoardServer } = require('../src/main/server');

async function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function runM2Tests() {
  console.log('====================================================');
  console.log('   SyncBoard Milestone 2: WSS Server & Auth Tests  ');
  console.log('====================================================\n');

  let passed = 0;
  let failed = 0;

  function assert(condition, testName) {
    if (condition) {
      console.log(`[PASS] ${testName}`);
      passed++;
    } else {
      console.error(`[FAIL] ${testName}`);
      failed++;
    }
  }

  // 1. Initialize DB and secrets
  db.initDatabase();
  secretManager.init();

  // 2. Start WSS TLS Server on test port 48625
  const TEST_PORT = 48625;
  console.log('--- 1. Testing TLS / WSS Server Startup ---');
  const serverInfo = await syncBoardServer.start(TEST_PORT);
  assert(serverInfo.port === TEST_PORT, `Server listening on port ${TEST_PORT}`);
  assert(
    serverInfo.certFingerprint && serverInfo.certFingerprint.length === 64,
    `Valid 64-character SHA-256 fingerprint: ${serverInfo.certFingerprint.slice(0, 16)}...`
  );

  // 3. Test Certificate Fingerprint Pinning Verification
  console.log('\n--- 2. Testing Certificate Fingerprint Pinning ---');
  const certInfo = await getOrCreateCertificate();

  // Establish TLS socket and read peer certificate DER to compute SHA-256 fingerprint
  const fingerprintVerified = await new Promise((resolve) => {
    const req = https.request(
      `https://127.0.0.1:${TEST_PORT}`,
      {
        rejectUnauthorized: false,
      },
      (res) => {
        const peerCert = res.socket.getPeerCertificate(true);
        const peerDer = peerCert.raw;
        const peerFp = crypto.createHash('sha256').update(peerDer).digest('hex').toLowerCase();
        resolve(peerFp === certInfo.fingerprint);
      }
    );
    req.on('error', (err) => {
      console.error('TLS Pinning check error:', err);
      resolve(false);
    });
    req.end();
  });

  assert(fingerprintVerified, 'Phone client verified TLS certificate fingerprint via SHA-256 pinning');

  // 4. Test QR Pairing Flow
  console.log('\n--- 3. Testing QR Pairing Handshake ---');
  const pairSession = await pairingManager.createPairingSession();
  const secondTokenSession = await pairingManager.createPairingSession();
  assert(pairSession.payload.pairToken.length > 20, 'Pair token generated');

  const testPhoneId = 'galaxy-s23-' + crypto.randomBytes(4).toString('hex');
  const testPhoneSecret = crypto.randomBytes(32).toString('hex');
  const testPhoneName = 'Samsung Galaxy S23 Ultra';

  let receivedVerifyCode = null;
  syncBoardServer.setEventCallback((event, data) => {
    if (event === 'event:pair-request') {
      receivedVerifyCode = data.verificationCode;
      // Simulate user clicking "Izinkan"
      setTimeout(() => {
        syncBoardServer.respondPairRequest(data.requestId, true);
      }, 50);
    }
  });

  // Phone connects to WSS
  const pairWs = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, {
    rejectUnauthorized: false,
  });

  const pairResult = await new Promise((resolve) => {
    pairWs.on('open', () => {
      // Send pair.request
      pairWs.send(
        JSON.stringify({
          type: 'pair.request',
          deviceId: testPhoneId,
          deviceName: testPhoneName,
          pairToken: pairSession.payload.pairToken,
          clientSecret: testPhoneSecret,
        })
      );
    });

    pairWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'pair.response') {
        resolve(msg);
      }
    });

    pairWs.on('error', (err) => {
      console.error('Pair WebSocket error:', err);
      resolve({ ok: false, error: err.message });
    });
  });

  assert(pairResult.ok === true, 'Pair response accepted with ok: true');
  assert(
    receivedVerifyCode && /^\d{3}-\d{3}$/.test(receivedVerifyCode),
    `6-Digit verification code displayed: ${receivedVerifyCode}`
  );

  // Check that device is now in SQLite database
  const savedDev = db.getDevice(testPhoneId);
  assert(savedDev && savedDev.name === testPhoneName, 'Device stored in SQLite devices table');

  // Check that secret is stored securely in secret storage (not in plain file/db)
  const storedSecret = secretManager.getDeviceSecret(testPhoneId);
  assert(storedSecret === testPhoneSecret, 'Client secret securely stored and retrievable via OS SafeStorage');

  // Close pairing connection
  pairWs.close();
  await sleep(100);

  // 5. Test Token Reuse Rejection
  console.log('\n--- 4. Testing Single-Use Token Reuse Rejection ---');
  const reuseWs = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, {
    rejectUnauthorized: false,
  });

  const reuseResult = await new Promise((resolve) => {
    reuseWs.on('open', () => {
      reuseWs.send(
        JSON.stringify({
          type: 'pair.request',
          deviceId: 'attacker-phone-id',
          deviceName: 'Hacker Phone',
          pairToken: pairSession.payload.pairToken, // Reusing consumed token!
          clientSecret: 'secret123',
        })
      );
    });

    reuseWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'pair.response') {
        resolve(msg);
      }
    });

    reuseWs.on('close', (code, reason) => {
      resolve({ ok: false, code, reason: reason.toString() });
    });
  });

  assert(
    reuseResult.ok === false,
    `Reused token was successfully rejected: "${reuseResult.reason}"`
  );
  reuseWs.close();
  await sleep(100);

  // 6. Test Reconnect Challenge-Response Auth
  console.log('\n--- 5. Testing Reconnect & HMAC-SHA256 Auth Handshake ---');
  const authWs = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, {
    rejectUnauthorized: false,
  });

  const clientNonce = crypto.randomBytes(16).toString('hex');

  const authResult = await new Promise((resolve) => {
    authWs.on('open', () => {
      // Step 1: Send auth.hello
      authWs.send(
        JSON.stringify({
          type: 'auth.hello',
          deviceId: testPhoneId,
          nonce: clientNonce,
        })
      );
    });

    authWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());

      // Step 2: Handle auth.challenge from desktop
      if (msg.type === 'auth.challenge') {
        const challenge = msg.challenge;
        // Step 3: Compute signature = HMAC-SHA256(clientSecret, challenge + nonce)
        const signature = crypto
          .createHmac('sha256', testPhoneSecret)
          .update(`${challenge}${clientNonce}`, 'utf8')
          .digest('hex');

        // Step 4: Send auth.response
        authWs.send(
          JSON.stringify({
            type: 'auth.response',
            signature,
          })
        );
      }

      // Step 5: Receive auth.ok
      if (msg.type === 'auth.ok') {
        resolve({ ok: true, msg });
      }
    });

    authWs.on('close', (code, reason) => {
      resolve({ ok: false, code, reason: reason.toString() });
    });
  });

  assert(authResult.ok === true, 'Reconnect auth handshake succeeded (received auth.ok)');
  assert(authResult.msg.deviceName !== undefined, `Desktop host identified as "${authResult.msg.deviceName}"`);

  // 7. Test Ping / Pong Heartbeat
  console.log('\n--- 6. Testing Heartbeat (Ping/Pong) ---');
  const pongReceived = await new Promise((resolve) => {
    authWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'pong') {
        resolve(true);
      }
    });
    authWs.send(JSON.stringify({ type: 'ping' }));
    setTimeout(() => resolve(false), 2000);
  });

  assert(pongReceived, 'Server replied to ping with pong frame');

  // 8. Test Invalid Signature Auth Rejection
  console.log('\n--- 7. Testing Invalid Signature Rejection ---');
  const badAuthWs = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, {
    rejectUnauthorized: false,
  });

  const badAuthRejected = await new Promise((resolve) => {
    badAuthWs.on('open', () => {
      badAuthWs.send(
        JSON.stringify({
          type: 'auth.hello',
          deviceId: testPhoneId,
          nonce: 'dummy-nonce',
        })
      );
    });

    badAuthWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'auth.challenge') {
        // Send fake bogus signature
        badAuthWs.send(
          JSON.stringify({
            type: 'auth.response',
            signature: '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff',
          })
        );
      }
    });

    badAuthWs.on('close', (code) => {
      // Should close with 4401
      resolve(code === 4401);
    });
  });

  assert(badAuthRejected, 'Server immediately closed connection on invalid HMAC signature (code 4401)');

  // 9. Test 1-to-1 QR blocking & prior token invalidation when paired
  console.log('\n--- 8. Testing Single-Device (1-to-1) QR Invalidation & Blocking ---');
  let createBlocked = false;
  try {
    await pairingManager.createPairingSession();
  } catch {
    createBlocked = true;
  }
  assert(createBlocked, 'createPairingSession() blocked while 1 device is already paired');

  const secondPhoneWs = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, {
    rejectUnauthorized: false,
  });
  const secondPairResult = await new Promise((resolve) => {
    secondPhoneWs.on('open', () => {
      secondPhoneWs.send(
        JSON.stringify({
          type: 'pair.request',
          deviceId: 'second-phone-id',
          deviceName: 'Second Phone',
          pairToken: secondTokenSession.payload.pairToken,
          clientSecret: 'second-secret',
        })
      );
    });
    secondPhoneWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'pair.response') resolve(msg);
    });
    secondPhoneWs.on('close', (code, reason) => {
      resolve({ ok: false, code, reason: reason.toString() });
    });
  });
  assert(secondPairResult.ok === false, '2nd device pair.request rejected while 1st device is paired');
  secondPhoneWs.close();
  await sleep(60);

  // 10. Test unauthenticated auth.hello-only client cannot send text or unpair
  console.log('\n--- 9. Testing Unauthenticated Client Rejection ---');
  const unauthWs = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, {
    rejectUnauthorized: false,
  });
  const unauthClosed = await new Promise((resolve) => {
    unauthWs.on('open', () => {
      unauthWs.send(JSON.stringify({ type: 'auth.hello', deviceId: testPhoneId, nonce: 'n1' }));
    });
    unauthWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'auth.challenge') {
        // Attempt unauthorized text.send before completing auth.response
        unauthWs.send(
          JSON.stringify({
            type: 'text.send',
            id: crypto.randomUUID(),
            kind: 'text',
            body: 'spoofed text',
            ts: Date.now(),
          })
        );
      }
    });
    unauthWs.on('close', (code) => resolve(code === 4401));
  });
  assert(unauthClosed, 'Client with only auth.hello (no valid HMAC) closed with 4401 on text.send');
  assert(db.getTransfers().length === 0, 'Unauthenticated text.send was NOT persisted to transfers');

  // 11. Test normal network disconnect preserves device & history
  console.log('\n--- 10. Testing Temporary Network Disconnect Preserves Pairing & History ---');
  db.addTransfer({
    id: crypto.randomUUID(),
    deviceId: testPhoneId,
    direction: 'incoming',
    kind: 'text',
    textBody: 'Riwayat sementara saat Wi-Fi putus',
    status: 'Selesai',
  });
  authWs.close(1000, 'Wi-Fi drop');
  await sleep(100);
  assert(db.getDevices().length === 1, 'Normal close preserves paired device in DB');
  assert(db.getTransfers().length === 1, 'Normal close preserves transfer history in DB');

  // Reconnect again for bi-directional unpair tests
  const reconnWs = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, { rejectUnauthorized: false });
  const reconnNonce = crypto.randomBytes(16).toString('hex');
  await new Promise((resolve) => {
    reconnWs.on('open', () => {
      reconnWs.send(JSON.stringify({ type: 'auth.hello', deviceId: testPhoneId, nonce: reconnNonce }));
    });
    reconnWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'auth.challenge') {
        const sig = crypto
          .createHmac('sha256', testPhoneSecret)
          .update(`${msg.challenge}${reconnNonce}`, 'utf8')
          .digest('hex');
        reconnWs.send(JSON.stringify({ type: 'auth.response', signature: sig }));
      } else if (msg.type === 'auth.ok') {
        resolve(true);
      }
    });
  });

  // 12. Test Desktop-initiated Putuskan notifies Phone (device.unpair + 4410) & wipes DB
  console.log('\n--- 11. Testing Desktop Disconnect/Unpair + History Wipe ---');
  let clearedEventFired = false;
  syncBoardServer.setEventCallback((event) => {
    if (event === 'event:transfers-cleared') clearedEventFired = true;
  });

  const phoneGotUnpair = new Promise((resolve) => {
    let sawUnpairMsg = false;
    reconnWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'device.unpair') sawUnpairMsg = true;
    });
    reconnWs.on('close', (code) => {
      resolve({ sawUnpairMsg, code });
    });
  });

  syncBoardServer.disconnectDevice(testPhoneId);
  const desktopUnpairRes = await phoneGotUnpair;
  assert(desktopUnpairRes.sawUnpairMsg === true, 'Phone received device.unpair frame from Desktop');
  assert(desktopUnpairRes.code === 4410, 'Phone WebSocket closed with code 4410');
  assert(db.getDevices().length === 0, 'Desktop DB cleared devices on disconnectDevice()');
  assert(db.getTransfers().length === 0, 'Desktop DB cleared ALL transfers on disconnectDevice()');
  assert(secretManager.getDeviceSecret(testPhoneId) === null, 'Desktop removed device secret on disconnectDevice()');
  assert(clearedEventFired, 'Server emitted event:transfers-cleared');

  // 13. Offline Phone reconnect after Desktop unpair receives auth.revoked + 4401
  console.log('\n--- 12. Testing Offline Phone Reconnect Receives auth.revoked ---');
  const revokedWs = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, { rejectUnauthorized: false });
  const revokedRes = await new Promise((resolve) => {
    let sawRevoked = false;
    revokedWs.on('open', () => {
      revokedWs.send(JSON.stringify({ type: 'auth.hello', deviceId: testPhoneId, nonce: 'n2' }));
    });
    revokedWs.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'auth.revoked') sawRevoked = true;
    });
    revokedWs.on('close', (code) => resolve({ sawRevoked, code }));
  });
  assert(revokedRes.sawRevoked === true && revokedRes.code === 4401, 'Revoked phone received auth.revoked + close 4401');

  // 14. Test Phone-initiated device.unpair wipes Desktop device, secret, & transfers
  console.log('\n--- 13. Testing Phone-initiated device.unpair Wipes Desktop ---');
  const pairSession2 = await pairingManager.createPairingSession();
  const phone2Id = 'phone-unpair-' + crypto.randomBytes(4).toString('hex');
  const phone2Secret = crypto.randomBytes(32).toString('hex');
  syncBoardServer.setEventCallback((event, data) => {
    if (event === 'event:pair-request') {
      setTimeout(() => syncBoardServer.respondPairRequest(data.requestId, true), 30);
    }
  });
  const pairWs2 = new WebSocket(`wss://127.0.0.1:${TEST_PORT}`, { rejectUnauthorized: false });
  await new Promise((resolve) => {
    pairWs2.on('open', () => {
      pairWs2.send(
        JSON.stringify({
          type: 'pair.request',
          deviceId: phone2Id,
          deviceName: 'Phone Two',
          pairToken: pairSession2.payload.pairToken,
          clientSecret: phone2Secret,
        })
      );
    });
    pairWs2.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      if (msg.type === 'pair.response' && msg.ok) resolve(true);
    });
  });

  db.addTransfer({
    id: crypto.randomUUID(),
    deviceId: phone2Id,
    direction: 'outgoing',
    kind: 'text',
    textBody: 'Pesan sebelum phone unpair',
    status: 'Selesai',
  });
  assert(db.getTransfers().length === 1, 'Transfer history present before phone unpair');

  pairWs2.send(JSON.stringify({ type: 'device.unpair', reason: 'Diputuskan oleh ponsel' }));
  await sleep(100);
  assert(db.getDevices().length === 0, 'Phone device.unpair removed device from Desktop DB');
  assert(db.getTransfers().length === 0, 'Phone device.unpair cleared ALL transfers on Desktop DB');
  assert(secretManager.getDeviceSecret(phone2Id) === null, 'Phone device.unpair removed secret from Desktop');

  // 15. Clean up and stop server
  await syncBoardServer.stop();
  console.log('\n[SyncBoard Server] Test server shut down cleanly.');
  fs.rmSync(tmpUserData, { recursive: true, force: true });

  // Summary
  console.log('\n====================================================');
  console.log(`M2 Test Results: ${passed} PASSED, ${failed} FAILED`);
  console.log('====================================================\n');

  if (failed > 0) process.exit(1);
}

runM2Tests().catch((err) => {
  console.error('M2 Tests error:', err);
  process.exit(1);
});
