const fs = require('fs');
const net = require('net');
const os = require('os');
const path = require('path');
const { GnomeIslandBridge, isSafeExternalUrl } = require('../src/main/gnomeIslandBridge');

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

function createNdjsonClient(socketPath) {
  return new Promise((resolve, reject) => {
    const messages = [];
    const waiters = [];
    let buffer = '';

    const socket = net.createConnection(socketPath, () => {
      resolve({
        socket,
        send(obj) {
          socket.write(`${JSON.stringify(obj)}\n`);
        },
        nextMessage(predicate, timeoutMs = 2000) {
          const existingIdx = messages.findIndex(predicate);
          if (existingIdx !== -1) {
            return Promise.resolve(messages.splice(existingIdx, 1)[0]);
          }
          return new Promise((res, rej) => {
            const timer = setTimeout(() => {
              rej(new Error('Timeout waiting for NDJSON message'));
            }, timeoutMs);
            waiters.push({ predicate, res, timer });
          });
        },
        close() {
          socket.destroy();
        },
      });
    });

    socket.setEncoding('utf8');
    socket.on('data', (chunk) => {
      buffer += chunk;
      let idx = buffer.indexOf('\n');
      while (idx !== -1) {
        const line = buffer.slice(0, idx).trim();
        buffer = buffer.slice(idx + 1);
        if (line.length > 0) {
          const parsed = JSON.parse(line);
          const waiterIdx = waiters.findIndex((w) => w.predicate(parsed));
          if (waiterIdx !== -1) {
            const [w] = waiters.splice(waiterIdx, 1);
            clearTimeout(w.timer);
            w.res(parsed);
          } else {
            messages.push(parsed);
          }
        }
        idx = buffer.indexOf('\n');
      }
    });
    socket.on('error', reject);
  });
}

(async () => {
  console.log('\n=============================================');
  console.log('   SyncBoard GNOME Island Bridge Unit Tests  ');
  console.log('=============================================\n');

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'syncboard-bridge-test-'));
  const socketPath = path.join(tmpDir, 'syncboard-island.sock');

  const settingsMap = {
    islandEnabled: 'true',
    theme: 'dark',
  };
  const calls = {
    sentTexts: [],
    offerResponses: [],
    cancelled: [],
    disconnected: [],
    removed: [],
    externalOpened: [],
    windowShown: 0,
    pairModalEvents: 0,
    settingsSentToWin: [],
    bgColors: [],
  };

  const mockDb = {
    getSetting: (k, def) => (k in settingsMap ? settingsMap[k] : def),
    setSetting: (k, v) => {
      settingsMap[k] = String(v);
    },
    getDevices: () => [
      { id: 'dev-1', name: 'Pixel 9', status: 'paired' },
    ],
    getTransfers: () => [
      { id: 'tr-1', kind: 'text', direction: 'incoming', textBody: 'Halo', status: 'Selesai', createdAt: 1000 },
    ],
  };

  const mockServer = {
    clients: new Map([[{}, { deviceId: 'dev-1' }]]),
    sendTextMessage: async (deviceId, text, kind) => {
      calls.sentTexts.push({ deviceId, text, kind });
      return { id: 'tr-new', deviceId, textBody: text, kind, status: 'Mengirim' };
    },
    respondFileOffer: (offerId, accept) => {
      calls.offerResponses.push({ offerId, accept });
      return true;
    },
    cancelTransfer: (id) => {
      calls.cancelled.push(id);
      return true;
    },
    disconnectDevice: (id) => {
      calls.disconnected.push(id);
      return true;
    },
    removeDevice: (id) => {
      calls.removed.push(id);
      return true;
    },
  };

  const mockMainWin = {
    isDestroyed: () => false,
    isMinimized: () => false,
    show: () => {
      calls.windowShown++;
    },
    focus: () => {},
    setBackgroundColor: (c) => {
      calls.bgColors.push(c);
    },
    webContents: {
      send: (ch, data) => {
        if (ch === 'event:open-pairing-modal') calls.pairModalEvents++;
        if (ch === 'settings:update') calls.settingsSentToWin.push(data);
      },
    },
  };

  const mockElectronApi = {
    nativeTheme: { shouldUseDarkColors: false },
    shell: {
      openExternal: (url) => calls.externalOpened.push(url),
      showItemInFolder: () => {},
    },
    clipboard: { writeText: () => {} },
  };

  const bridge = new GnomeIslandBridge();
  bridge.start(() => mockMainWin, {
    socketPath,
    db: mockDb,
    syncBoardServer: mockServer,
    electronApi: mockElectronApi,
  });

  await new Promise((r) => setTimeout(r, 80));

  const sockStat = fs.statSync(socketPath);
  assert((sockStat.mode & 0o777) === 0o600, 'Unix domain socket has 0600 permissions');

  const client = await createNdjsonClient(socketPath);
  const snapshot = await client.nextMessage((m) => m.type === 'state.snapshot');
  assert(snapshot.enabled === true && snapshot.theme === 'dark' && snapshot.isDark === true, 'Initial snapshot reflects settings');
  assert(snapshot.devices.length === 1 && snapshot.devices[0].status === 'connected', 'Initial snapshot maps active device status');
  assert(snapshot.transfers.length === 1 && snapshot.transfers[0].id === 'tr-1', 'Initial snapshot includes transfers');
  assert(bridge.hasConnectedClients() === true, 'hasConnectedClients() returns true while connected');

  // Outbound broadcast test
  bridge.sendActivity({ id: 'act-1', type: 'file_offer', filename: 'dokumen.pdf', size: 1024 });
  const actMsg = await client.nextMessage((m) => m.type === 'activity');
  assert(actMsg.activity.filename === 'dokumen.pdf', 'Outbound activity broadcast delivered');

  bridge.toggle();
  const toggleMsg = await client.nextMessage((m) => m.type === 'island.toggle');
  assert(toggleMsg.type === 'island.toggle', 'Outbound toggle broadcast delivered');

  // Inbound sendText (verify byte-identical spaces preserved!)
  const untrimmedBody = '  pesan dengan spasi awal & akhir  ';
  client.send({ action: 'sendText', text: untrimmedBody, kind: 'text', deviceId: 'dev-1' });
  const trUpdate = await client.nextMessage((m) => m.type === 'transfers.update');
  assert(trUpdate.type === 'transfers.update', 'sendText triggers transfers.update broadcast');
  assert(calls.sentTexts.length === 1 && calls.sentTexts[0].text === untrimmedBody, 'sendText preserves exact untrimmed UTF-8 text');

  // Inbound respondFileOffer, cancelTransfer, disconnectDevice, removeDevice
  client.send({ action: 'respondFileOffer', offerId: 'off-9', accept: true });
  client.send({ action: 'cancelTransfer', id: 'tr-99' });
  client.send({ action: 'disconnectDevice', id: 'dev-1' });
  client.send({ action: 'removeDevice', id: 'dev-1' });
  client.send({ action: 'openPairModal' });
  await new Promise((r) => setTimeout(r, 60));

  assert(calls.offerResponses[0]?.offerId === 'off-9' && calls.offerResponses[0]?.accept === true, 'respondFileOffer forwarded');
  assert(calls.cancelled[0] === 'tr-99', 'cancelTransfer forwarded');
  assert(calls.disconnected[0] === 'dev-1', 'disconnectDevice forwarded');
  assert(calls.removed[0] === 'dev-1', 'removeDevice forwarded');
  assert(calls.windowShown === 0 && calls.pairModalEvents === 0, 'openPairModal blocked when device already paired');

  const pairErrMsg = await client.nextMessage((m) => m.type === 'action.error' && m.action === 'openPairModal');
  assert(Boolean(pairErrMsg.error), 'openPairModal returns action.error when device already paired');

  // When no device is paired, openPairModal shows mainWindow and emits event:open-pairing-modal
  mockDb.getDevices = () => [];
  mockServer.clients.clear();
  client.send({ action: 'openPairModal' });
  await new Promise((r) => setTimeout(r, 60));
  assert(calls.windowShown === 1 && calls.pairModalEvents === 1, 'openPairModal shows mainWindow and emits event when unpaired');

  // Inbound saveSetting theme
  client.send({ action: 'saveSetting', key: 'theme', value: 'light' });
  const settingsMsg = await client.nextMessage((m) => m.type === 'settings.update');
  assert(settingsMsg.theme === 'light' && settingsMsg.isDark === false, 'saveSetting theme broadcasts updated theme');
  assert(calls.bgColors.includes('#F3F3F3'), 'saveSetting theme updates mainWindow background');
  assert(calls.settingsSentToWin.some((s) => s.key === 'theme' && s.value === 'light'), 'saveSetting forwards settings:update to mainWindow');

  // URL safety checks
  assert(isSafeExternalUrl('https://example.com/path') === true, 'isSafeExternalUrl allows https');
  assert(isSafeExternalUrl('http://localhost:8080') === true, 'isSafeExternalUrl allows http');
  assert(isSafeExternalUrl('file:///etc/passwd') === false, 'isSafeExternalUrl blocks file://');
  assert(isSafeExternalUrl('javascript:alert(1)') === false, 'isSafeExternalUrl blocks javascript:');

  client.send({ action: 'openExternal', url: 'https://syncboard.local/docs' });
  client.send({ action: 'openExternal', url: 'file:///etc/passwd' });
  const errMsg = await client.nextMessage((m) => m.type === 'action.error' && m.action === 'openExternal');
  assert(Boolean(errMsg.error), 'Unsafe openExternal returns action.error');
  assert(calls.externalOpened.length === 1 && calls.externalOpened[0] === 'https://syncboard.local/docs', 'Only safe https URL opened via shell.openExternal');

  client.close();
  await new Promise((r) => setTimeout(r, 50));
  bridge.stop();
  assert(!fs.existsSync(socketPath), 'stop() removes Unix socket file');

  fs.rmSync(tmpDir, { recursive: true, force: true });

  console.log('\n=============================================');
  console.log(`GNOME Bridge Results: ${passed} PASSED, ${failed} FAILED`);
  console.log('=============================================\n');
  if (failed > 0) process.exit(1);
})();
