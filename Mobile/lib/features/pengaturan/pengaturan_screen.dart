import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/db/models.dart';
import '../../core/db/settings_provider.dart';
import '../../core/service/floating_overlay_service.dart';
import '../../core/transfers/transfers_provider.dart';
import '../../shared/theme/app_theme.dart';

class PengaturanScreen extends ConsumerStatefulWidget {
  const PengaturanScreen({super.key});

  @override
  ConsumerState<PengaturanScreen> createState() => _PengaturanScreenState();
}

class _PengaturanScreenState extends ConsumerState<PengaturanScreen>
    with WidgetsBindingObserver {
  bool _hasOverlayPermission = false;
  bool _isVivoDevice = false;
  bool _awaitingOverlayPermission = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshOverlayStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _handleResumePermissionCheck();
    }
  }

  Future<void> _refreshOverlayStatus() async {
    final granted = await FloatingOverlayService.hasOverlayPermission();
    final isVivo = await FloatingOverlayService.isVivoDevice();
    if (!mounted) return;
    setState(() {
      _hasOverlayPermission = granted;
      _isVivoDevice = isVivo;
    });
  }

  Future<void> _handleResumePermissionCheck() async {
    final granted = await FloatingOverlayService.hasOverlayPermission();
    if (!mounted) return;

    final wasAwaiting = _awaitingOverlayPermission;
    _awaitingOverlayPermission = false;

    setState(() {
      _hasOverlayPermission = granted;
    });

    if (wasAwaiting) {
      if (granted) {
        await ref.read(settingsProvider.notifier).updateAutoFloatingBubble(true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                "Izin diberikan. Mode Mengambang sekarang aktif!",
              ),
            ),
          );
        }
      } else {
        await ref.read(settingsProvider.notifier).updateAutoFloatingBubble(false);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                "Izin \"Tampilkan di atas aplikasi lain\" belum diaktifkan.",
              ),
            ),
          );
        }
      }
    }
  }

  Future<void> _onToggleFloatingBubble(bool enable) async {
    if (!enable) {
      await ref.read(settingsProvider.notifier).updateAutoFloatingBubble(false);
      await FloatingOverlayService.stopOverlay();
      return;
    }

    final granted = await FloatingOverlayService.hasOverlayPermission();
    if (!mounted) return;

    if (granted) {
      setState(() => _hasOverlayPermission = true);
      await ref.read(settingsProvider.notifier).updateAutoFloatingBubble(true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "Mode Mengambang aktif. Gelembung akan muncul saat aplikasi diminimalkan.",
            ),
          ),
        );
      }
      return;
    }

    final proceed = await _showOverlayEducationDialog(context);
    if (proceed == true) {
      _awaitingOverlayPermission = true;
      await FloatingOverlayService.requestOverlayPermission();
    }
  }

  Future<bool?> _showOverlayEducationDialog(BuildContext context) {
    final p = context.palette;

    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: p.tile,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: p.border, width: 1),
              ),
              child: Icon(Icons.layers_outlined, color: p.accent, size: 20),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text("Izin Tampilkan di Atas Aplikasi Lain"),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "Agar SyncBoard dapat mengecil menjadi gelembung mengambang di tepi layar saat Anda membuka aplikasi lain, berikan izin \"Tampilkan di atas aplikasi lain\" pada halaman pengaturan Android berikutnya.",
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.surfaceInset,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.border, width: 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.info_outline_rounded, size: 15, color: p.accent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _isVivoDevice
                                ? "Catatan Penting Perangkat Vivo (Funtouch OS 14)"
                                : "Catatan Pengguna Vivo Funtouch OS 14",
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      "Jika gelembung tidak muncul atau tertahan sistem saat di latar belakang, buka Pengaturan → Aplikasi → SyncBoard → Izin, aktifkan \"Tampilkan jendela pop-up saat berjalan di latar belakang\", lalu atur penggunaan baterai ke \"Tidak dibatasi\".",
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.textMuted,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Nanti Saja"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Buka Pengaturan Izin"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = ref.watch(settingsProvider);
    final isDark = p.brightness == Brightness.dark;
    final missingOverlayPerm = settings.autoFloatingBubble && !_hasOverlayPermission;

    return Scaffold(
      backgroundColor: p.chatBg,
      appBar: AppBar(
        title: const Text("Pengaturan"),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Section 1: Penyimpanan Berkas
          _buildSectionHeader(p, Icons.folder_outlined, "PENYIMPANAN BERKAS"),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surfaceInset,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border, width: 1),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: p.tile,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.border, width: 1),
                      ),
                      child: Icon(Icons.folder_outlined, color: p.accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Folder Unduhan SyncBoard",
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.text),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            settings.saveFolder,
                            style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: p.textMuted),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () async {
                        try {
                          final String? selectedDirectory = await FilePicker.platform.getDirectoryPath();
                          if (selectedDirectory != null) {
                            await ref.read(settingsProvider.notifier).updateSaveFolder(selectedDirectory);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text("Folder unduhan diubah ke: $selectedDirectory")),
                              );
                            }
                          }
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text("Gagal memilih folder: $e")),
                            );
                          }
                        }
                      },
                      child: const Text("Ubah", style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 20),

          // Section 2: Mode Retensi & Privasi (selectable cards matching Desktop)
          _buildSectionHeader(p, Icons.shield_outlined, "MODE RIWAYAT & PRIVASI"),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildRetentionModeCard(
                    p: p,
                    title: "Mode Simpan (Permanen)",
                    subtitle: "Semua teks dan catatan transfer disimpan terus di perangkat ini sampai dihapus manual.",
                    isSelected: settings.retentionMode == RetentionMode.save,
                    onTap: () => ref.read(settingsProvider.notifier).updateRetentionMode(RetentionMode.save),
                  ),
                  const SizedBox(height: 10),
                  _buildRetentionModeCard(
                    p: p,
                    title: "Mode Kirim Sekali (Ephemeral)",
                    subtitle: "Teks dan riwayat transfer otomatis dihapus dari perangkat ini setelah masa retensi berakhir.",
                    isSelected: settings.retentionMode == RetentionMode.sendOnce,
                    onTap: () => ref.read(settingsProvider.notifier).updateRetentionMode(RetentionMode.sendOnce),
                  ),

                  // Duration selector if Kirim Sekali is active
                  if (settings.retentionMode == RetentionMode.sendOnce) ...[
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: p.surfaceInset,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: p.border, width: 1),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Masa Retensi Mode Kirim Sekali",
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final entry in [
                                const MapEntry(15, "15 Menit"),
                                const MapEntry(60, "1 Jam"),
                                const MapEntry(1440, "24 Jam"),
                              ])
                                InkWell(
                                  onTap: () => ref.read(settingsProvider.notifier).updateRetentionDuration(entry.key),
                                  borderRadius: BorderRadius.circular(999),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: settings.retentionDurationMinutes == entry.key
                                          ? p.accent
                                          : p.surface,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: settings.retentionDurationMinutes == entry.key
                                            ? p.accent
                                            : p.chipBorder,
                                        width: 1,
                                      ),
                                    ),
                                    child: Text(
                                      entry.value,
                                      style: TextStyle(
                                        color: settings.retentionDurationMinutes == entry.key
                                            ? p.onAccent
                                            : p.textSecondary,
                                        fontWeight: settings.retentionDurationMinutes == entry.key
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 12),

                  // Mandatory retention note in Indonesian
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: p.surfaceInset,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.border, width: 1),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline_rounded, size: 16, color: p.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "Menghapus riwayat hanya berlaku di perangkat ini; berkas yang tersimpan di perangkat lain tidak ikut terhapus.",
                            style: TextStyle(fontSize: 11, color: p.textMuted, height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 20),

          // Section 3: Persetujuan Berkas
          _buildSectionHeader(p, Icons.verified_user_outlined, "PERSETUJUAN BERKAS"),
          Card(
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              title: Text(
                "Konfirmasi Penerimaan File",
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.text),
              ),
              subtitle: Text(
                "Tampilkan pilihan konfirmasi Terima / Tolak untuk setiap tawaran berkas masuk dari desktop.",
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
              value: settings.requireFileConfirmation,
              onChanged: (val) {
                ref.read(settingsProvider.notifier).updateRequireConfirmation(val);
              },
            ),
          ),

          const SizedBox(height: 20),

          // Section 4: Mode Mengambang (Floating Bubble / Mini Window)
          _buildSectionHeader(p, Icons.picture_in_picture_alt_rounded, "MODE MENGAMBANG"),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  title: Text(
                    "Mode Mengambang",
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.text),
                  ),
                  subtitle: Text(
                    "Menampilkan gelembung SyncBoard di tepi layar saat aplikasi diminimalkan untuk mengakses chat & riwayat dengan cepat.",
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                  value: settings.autoFloatingBubble,
                  onChanged: _onToggleFloatingBubble,
                ),
                if (missingOverlayPerm)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: p.dangerBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.dangerBorder, width: 1),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.warning_amber_rounded, size: 18, color: p.dangerText),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              "Izin \"Tampilkan di atas aplikasi lain\" belum aktif sehingga gelembung tidak dapat muncul.",
                              style: TextStyle(fontSize: 11.5, color: p.dangerText, height: 1.35),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () async {
                              final proceed = await _showOverlayEducationDialog(context);
                              if (proceed == true) {
                                _awaitingOverlayPermission = true;
                                await FloatingOverlayService.requestOverlayPermission();
                              }
                            },
                            child: const Text("Beri Izin", style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Section 5: Tema & Tampilan (Desktop segmented control style!)
          _buildSectionHeader(p, Icons.dark_mode_outlined, "TAMPILAN & TEMA"),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Tema Tampilan",
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.text),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "Pilih mode gelap, terang, atau sesuaikan dengan sistem operasi",
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                  const SizedBox(height: 12),

                  // Segmented Control matching Desktop Pengaturan.tsx
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: p.controlTrack,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.border, width: 1),
                    ),
                    child: Row(
                      children: [
                        _buildThemeSegment(
                          p: p,
                          isDark: isDark,
                          icon: Icons.dark_mode_outlined,
                          label: "Gelap",
                          selected: settings.themeMode == ThemeModeOption.dark,
                          onTap: () => ref.read(settingsProvider.notifier).updateThemeMode(ThemeModeOption.dark),
                        ),
                        const SizedBox(width: 4),
                        _buildThemeSegment(
                          p: p,
                          isDark: isDark,
                          icon: Icons.light_mode_outlined,
                          label: "Terang",
                          selected: settings.themeMode == ThemeModeOption.light,
                          onTap: () => ref.read(settingsProvider.notifier).updateThemeMode(ThemeModeOption.light),
                        ),
                        const SizedBox(width: 4),
                        _buildThemeSegment(
                          p: p,
                          isDark: isDark,
                          icon: Icons.desktop_windows_outlined,
                          label: "Sistem",
                          selected: settings.themeMode == ThemeModeOption.system,
                          onTap: () => ref.read(settingsProvider.notifier).updateThemeMode(ThemeModeOption.system),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 20),

          // Section 6: Data & Privasi (Desktop danger button style)
          _buildSectionHeader(p, Icons.delete_outline_rounded, "DATA & PRIVASI"),
          InkWell(
            onTap: () => _confirmClearHistory(context),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.dangerBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.dangerBorder, width: 1),
              ),
              child: Row(
                children: [
                  Icon(Icons.delete_outline_rounded, color: p.dangerText, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Hapus Semua Riwayat Transfer",
                          style: TextStyle(
                            color: p.dangerText,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Kosongkan seluruh rekaman teks dan aktivitas transfer di perangkat ini.",
                          style: TextStyle(color: p.dangerText.withValues(alpha: 0.85), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 20),

          // Section 6: Tentang SyncBoard
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: p.tile,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: p.border, width: 1),
                        ),
                        child: Icon(Icons.sync_alt_rounded, color: p.accent, size: 16),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        "SyncBoard Mobile v1.0.0",
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.text),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    "Permudah transfer teks, tautan atau file",
                    style: TextStyle(fontSize: 11, color: p.textMuted, height: 1.4),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildRetentionModeCard({
    required SyncBoardPalette p,
    required String title,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSelected ? p.accentSelectedBg : p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? p.accent : p.chipBorder,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.text),
                ),
                if (isSelected)
                  Icon(Icons.check_circle_outline_rounded, size: 17, color: p.accent),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(fontSize: 12, color: p.textMuted, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeSegment({
    required SyncBoardPalette p,
    required bool isDark,
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? p.controlSelected : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: (selected && !isDark)
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 2,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? p.controlSelectedText : p.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? p.controlSelectedText : p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(SyncBoardPalette p, IconData icon, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 15, color: p.accent),
          const SizedBox(width: 6),
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: p.accent,
              letterSpacing: 0.7,
            ),
          ),
        ],
      ),
    );
  }

  void _confirmClearHistory(BuildContext context) {
    final p = context.palette;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Hapus Semua Riwayat?"),
        content: const Text(
          "Menghapus riwayat hanya berlaku di perangkat ini; berkas yang tersimpan tetap ada di penyimpanan.",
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
            onPressed: () {
              ref.read(transfersProvider.notifier).clearAll();
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text("Semua riwayat transfer telah dibersihkan")),
              );
            },
            child: const Text("Ya, Hapus"),
          ),
        ],
      ),
    );
  }
}
