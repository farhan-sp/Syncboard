import { Tray, Menu, nativeImage, BrowserWindow } from 'electron';
import { getIslandWindow, isIslandVisible, setIslandVisibility } from './island';
import * as db from './db';

let tray: Tray | null = null;

export function updateTrayMenu(mainWindow: BrowserWindow, onQuit: () => void) {
  if (!tray) return;

  const islandVisible =
    typeof isIslandVisible === 'function'
      ? isIslandVisible()
      : Boolean(getIslandWindow() && !getIslandWindow()!.isDestroyed() && getIslandWindow()!.isVisible());

  const contextMenu = Menu.buildFromTemplate([
    {
      label: 'Buka SyncBoard',
      click: () => {
        mainWindow.show();
        mainWindow.focus();
      },
    },
    {
      label: islandVisible ? 'Sembunyikan Island' : 'Tampilkan Island',
      click: () => {
        const nextVisible = !islandVisible;
        try {
          db.setSetting('islandEnabled', String(nextVisible));
        } catch {}
        setIslandVisibility(nextVisible);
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

export function setupTray(mainWindow: BrowserWindow, onQuit: () => void) {
  if (tray) return tray;

  const icon = nativeImage.createFromBuffer(
    Buffer.from(
      'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAZElEQVQ4T2NkoBAwUqifYdQAYgz4//8/AxZ1DEyMTChyTFCMzQA0uQxUgzYwMDAwMLIxMhKnGBuACRhGFtCEhSEqGFiJdQA+v5DjyEKYkYyMjAx4XUHOu5R4nxgDkL0OM0yJ9wEAAZon2jI6p4AAAAAASUVORK5CYII=',
      'base64'
    )
  );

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

export function destroyTray() {
  if (tray) {
    tray.destroy();
    tray = null;
  }
}

export default {
  setupTray,
  updateTrayMenu,
  destroyTray,
};
