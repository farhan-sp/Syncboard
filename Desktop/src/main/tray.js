const { Tray, Menu, nativeImage } = require('electron');
const path = require('path');
const fs = require('fs');

let tray = null;

function updateTrayMenu(mainWindow, onQuit) {
  if (!tray) return;

  let isIslandVisibleState = false;
  let setIslandVisibility = null;
  try {
    const islandModule = require('./island');
    if (typeof islandModule.isIslandVisible === 'function') {
      isIslandVisibleState = islandModule.isIslandVisible();
    } else {
      const islandWin = islandModule.getIslandWindow();
      isIslandVisibleState = Boolean(islandWin && !islandWin.isDestroyed() && islandWin.isVisible());
    }
    setIslandVisibility = islandModule.setIslandVisibility;
  } catch {}

  const contextMenu = Menu.buildFromTemplate([
    {
      label: 'Buka SyncBoard',
      click: () => {
        mainWindow.show();
        mainWindow.focus();
      },
    },
    {
      label: isIslandVisibleState ? 'Sembunyikan Island' : 'Tampilkan Island',
      click: () => {
        const nextVisible = !isIslandVisibleState;
        try {
          const db = require('./db');
          db.setSetting('islandEnabled', String(nextVisible));
        } catch {}
        if (setIslandVisibility) {
          setIslandVisibility(nextVisible);
        }
        if (mainWindow && !mainWindow.isDestroyed()) {
          mainWindow.webContents.send('settings:update', { key: 'islandEnabled', value: nextVisible });
        }
        updateTrayMenu(mainWindow, onQuit);
      },
    },
    {
      label: 'Status: Server TLS Aktif',
      enabled: false,
    },
    { type: 'separator' },
    {
      label: 'Keluar',
      click: () => {
        onQuit();
      },
    },
  ]);

  tray.setContextMenu(contextMenu);
}

function resolveTrayIcon() {
  const candidates = [
    path.join(__dirname, 'assets/tray-icon.png'),
    path.join(__dirname, '../../src/main/assets/tray-icon.png'),
    path.join(__dirname, 'assets/icon.png'),
    path.join(__dirname, '../../build/icon.png'),
  ];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) {
      const img = nativeImage.createFromPath(candidate);
      if (!img.isEmpty()) {
        return img.resize({ width: 22, height: 22 });
      }
    }
  }
  return nativeImage.createEmpty();
}

function setupTray(mainWindow, onQuit) {
  if (tray) return tray;

  const icon = resolveTrayIcon();

  tray = new Tray(icon);
  tray.setToolTip('SyncBoard Desktop - Lokal Wi-Fi P2P');

  updateTrayMenu(mainWindow, onQuit);

  tray.on('double-click', () => {
    mainWindow.show();
    mainWindow.focus();
  });

  tray.on('right-click', () => {
    updateTrayMenu(mainWindow, onQuit);
  });

  return tray;
}

function destroyTray() {
  if (tray) {
    tray.destroy();
    tray = null;
  }
}

module.exports = {
  setupTray,
  updateTrayMenu,
  destroyTray,
};
