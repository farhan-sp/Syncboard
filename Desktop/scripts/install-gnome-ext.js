const fs = require('fs');
const path = require('path');
const os = require('os');
const { spawnSync } = require('child_process');

const UUID = 'syncboard-island@syncboard.local';
const SOURCE_DIR = path.resolve(__dirname, '../gnome-extension', UUID);
const TARGET_PARENT = path.join(os.homedir(), '.local', 'share', 'gnome-shell', 'extensions');
const TARGET_LINK = path.join(TARGET_PARENT, UUID);

function runGnomeExtensions(args) {
  return spawnSync('gnome-extensions', args, { encoding: 'utf8' });
}

function uninstall() {
  runGnomeExtensions(['disable', UUID]);

  if (!fs.existsSync(TARGET_LINK)) {
    try {
      fs.lstatSync(TARGET_LINK);
    } catch {
      console.log(`[install:gnome-ext] Symlink tidak ditemukan di ${TARGET_LINK}.`);
      return;
    }
  }

  const stat = fs.lstatSync(TARGET_LINK);
  if (stat.isSymbolicLink()) {
    fs.unlinkSync(TARGET_LINK);
    console.log(`[install:gnome-ext] Symlink dihapus: ${TARGET_LINK}`);
  } else {
    console.error(`[install:gnome-ext] ${TARGET_LINK} bukan symlink. Hapus secara manual jika diperlukan.`);
    process.exitCode = 1;
  }
}

function install() {
  if (!fs.existsSync(SOURCE_DIR)) {
    console.error(`[install:gnome-ext] Sumber ekstensi tidak ditemukan: ${SOURCE_DIR}`);
    process.exitCode = 1;
    return;
  }

  fs.mkdirSync(TARGET_PARENT, { recursive: true });

  let existingStat = null;
  try {
    existingStat = fs.lstatSync(TARGET_LINK);
  } catch {
    existingStat = null;
  }

  if (existingStat) {
    if (existingStat.isSymbolicLink()) {
      fs.unlinkSync(TARGET_LINK);
    } else {
      console.error(
        `[install:gnome-ext] Direktori non-symlink sudah ada di ${TARGET_LINK}. Hapus atau pindahkan terlebih dahulu.`
      );
      process.exitCode = 1;
      return;
    }
  }

  fs.symlinkSync(SOURCE_DIR, TARGET_LINK, 'dir');
  console.log(`[install:gnome-ext] Symlink dibuat: ${TARGET_LINK} -> ${SOURCE_DIR}`);

  const infoRes = runGnomeExtensions(['info', UUID]);
  if (infoRes.status === 0) {
    const enableRes = runGnomeExtensions(['enable', UUID]);
    if (enableRes.status === 0) {
      console.log(`[install:gnome-ext] Ekstensi "${UUID}" berhasil dideteksi dan diaktifkan!`);
    } else {
      console.log(
        `[install:gnome-ext] Ekstensi terdeteksi oleh GNOME Shell. Aktifkan secara manual dengan:\n  gnome-extensions enable ${UUID}`
      );
    }
  } else {
    console.log('\n[install:gnome-ext] Catatan GNOME Wayland:');
    console.log('Ekstensi baru di ~/.local/share/gnome-shell/extensions/ baru terdeteksi setelah sesi GNOME dimulai ulang.');
    console.log('Langkah berikutnya:');
    console.log('  1. Logout lalu login kembali (1x saja).');
    console.log(`  2. Jalankan: gnome-extensions enable ${UUID}`);
    console.log('  3. Jalankan aplikasi SyncBoard Desktop seperti biasa.');
  }
}

if (process.argv.includes('--uninstall')) {
  uninstall();
} else {
  install();
}
