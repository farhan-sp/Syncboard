import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/connection/connection_provider.dart';
import '../../core/db/models.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/device_card.dart';

class PerangkatScreen extends ConsumerWidget {
  const PerangkatScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final trustedDevices = ref.watch(trustedDevicesProvider);
    final activeDevice = ref.watch(activeDeviceProvider).valueOrNull;
    final connectionStatus = ref.watch(connectionStatusProvider);
    final connectionManager = ref.watch(connectionManagerProvider);

    final isConnected = connectionStatus == ConnectionStatus.connected;

    return Scaffold(
      backgroundColor: p.chatBg,
      appBar: AppBar(
        title: const Text("Perangkat"),
        actions: [
          IconButton(
            tooltip: "Pengaturan",
            icon: Icon(Icons.settings_outlined, color: p.textSecondary),
            onPressed: () => context.go('/pengaturan'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // "Pasangkan Perangkat Baru" Button matching Desktop CTA
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: p.onAccent,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
            label: const Text(
              "Pasangkan Perangkat Baru",
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            onPressed: () => context.push('/pasangkan'),
          ),

          const SizedBox(height: 22),

          // Header: Perangkat Tepercaya
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Daftar Perangkat Tepercaya (${trustedDevices.length})",
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text),
              ),
              if (activeDevice != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isConnected ? p.accentTintBg : p.badgeBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: isConnected ? p.accentTintBg : p.badgeBorder,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    isConnected ? "1 Terhubung" : connectionStatus.label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: isConnected ? p.accentTintText : p.textMuted,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),

          // Devices list
          if (trustedDevices.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: p.tile,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: p.border, width: 1),
                      ),
                      child: Icon(Icons.devices_other_rounded, size: 28, color: p.iconMuted),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      "Belum ada perangkat desktop terpasang",
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: p.text),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      "Tekan tombol di atas untuk memindai kode QR dari aplikasi desktop SyncBoard.",
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          else
            ...trustedDevices.map((device) {
              final isCurrentDevice = activeDevice?.deviceId == device.deviceId;
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DeviceCard(
                  device: device.copyWith(
                    isActive: isCurrentDevice && isConnected,
                  ),
                  onRename: () => _showRenameDialog(context, ref, device),
                  onDisconnect: () async {
                    await connectionManager.disconnect();
                    ref.read(activeDeviceProvider.notifier).setDevice(null);
                    ref.read(connectionStatusProvider.notifier).state = ConnectionStatus.disconnected;
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text("Koneksi ke ${device.name} diputuskan")),
                      );
                    }
                  },
                  onConnect: () async {
                    ref.read(activeDeviceProvider.notifier).setDevice(device);
                    await connectionManager.connectToDevice(device);
                  },
                  onUnpair: () => _confirmUnpair(context, ref, device),
                ),
              );
            }),

          const SizedBox(height: 16),

          // Connection Troubleshooting Card matching Desktop Perangkat.tsx
          Card(
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: p.tile,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: p.border, width: 1),
                  ),
                  child: Icon(Icons.help_outline_rounded, color: p.accent, size: 20),
                ),
                title: Text(
                  "Bantuan Pemecahan Masalah Wi-Fi",
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  _buildTroubleshootItem(
                    p,
                    Icons.wifi_rounded,
                    "1. Jaringan Wi-Fi Sama",
                    "Ponsel dan desktop harus terhubung ke router Wi-Fi lokal yang sama tanpa isolasi klien (AP isolation).",
                  ),
                  const SizedBox(height: 8),
                  _buildTroubleshootItem(
                    p,
                    Icons.security_rounded,
                    "2. Port & Firewall Desktop",
                    "Desktop membuka server WSS pada port 48620. Pastikan firewall Windows/Linux mengizinkan akses koneksi masuk.",
                  ),
                  const SizedBox(height: 8),
                  _buildTroubleshootItem(
                    p,
                    Icons.vpn_lock_rounded,
                    "3. Verifikasi Sidik Jari TLS",
                    "Aplikasi memvalidasi sidik jari SHA-256 sertifikat desktop secara otomatis demi mencegah serangan perantara.",
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTroubleshootItem(
    SyncBoardPalette p,
    IconData icon,
    String title,
    String desc,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceInset,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: p.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.text)),
                const SizedBox(height: 2),
                Text(desc, style: TextStyle(fontSize: 12, color: p.textMuted, height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showRenameDialog(BuildContext context, WidgetRef ref, DeviceItem device) {
    final p = context.palette;
    final controller = TextEditingController(text: device.name);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Ganti Nama Perangkat"),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: p.text),
          decoration: InputDecoration(
            labelText: "Nama Perangkat",
            labelStyle: TextStyle(color: p.textMuted),
            filled: true,
            fillColor: p.surfaceInset,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: p.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: p.accent, width: 1.5),
            ),
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Batal"),
          ),
          FilledButton(
            onPressed: () {
              final newName = controller.text.trim();
              if (newName.isNotEmpty) {
                ref.read(trustedDevicesProvider.notifier).rename(device.deviceId, newName);
                if (ref.read(activeDeviceProvider).valueOrNull?.deviceId == device.deviceId) {
                  ref.read(activeDeviceProvider.notifier).setDevice(device.copyWith(name: newName));
                }
              }
              Navigator.pop(ctx);
            },
            child: const Text("Simpan"),
          ),
        ],
      ),
    );
  }

  void _confirmUnpair(BuildContext context, WidgetRef ref, DeviceItem device) {
    final p = context.palette;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Hapus Pasangan Perangkat?"),
        content: Text(
          "Kunci enkripsi aman dan status kepercayaan untuk '${device.name}' akan dihapus secara permanen dari penyimpanan aman perangkat ini.",
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Batal"),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              backgroundColor: p.dangerBg,
              foregroundColor: p.dangerText,
              side: BorderSide(color: p.dangerBorder, width: 1),
            ),
            onPressed: () async {
              await ref.read(connectionManagerProvider).unpairDevice(device.deviceId);
              ref.read(trustedDevicesProvider.notifier).unpair(device.deviceId);
              if (ref.read(activeDeviceProvider).valueOrNull?.deviceId == device.deviceId) {
                ref.read(activeDeviceProvider.notifier).setDevice(null);
                ref.read(connectionStatusProvider.notifier).state = ConnectionStatus.disconnected;
              }
              if (context.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text("Pasangan ${device.name} telah dihapus")),
                );
              }
            },
            child: const Text("Hapus Pasangan"),
          ),
        ],
      ),
    );
  }
}
