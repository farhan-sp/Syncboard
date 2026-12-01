import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../core/connection/connection_provider.dart';
import '../../core/connection/tls_pinned_client.dart';
import '../../core/db/settings_provider.dart';
import '../../core/pairing/pairing_manager.dart';
import '../../core/protocol/protocol_models.dart';
import '../../shared/theme/app_theme.dart';

class PairingScreen extends ConsumerStatefulWidget {
  final PairingManager? pairingManager;
  final bool requestCameraPermissionOnInit;
  final Stream<String>? testQrStream;

  const PairingScreen({
    super.key,
    this.pairingManager,
    this.requestCameraPermissionOnInit = true,
    this.testQrStream,
  });

  @override
  ConsumerState<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends ConsumerState<PairingScreen> {
  final MobileScannerController _scannerController = MobileScannerController();
  bool _hasCameraPermission = false;
  bool _isConnecting = false;
  bool _isSheetOpen = false;
  bool _isCompletingPairing = false;
  String? _errorTitle;
  String? _errorMessage;

  late final PairingManager _pairingManager;
  StreamSubscription<String>? _testQrSub;

  @override
  void initState() {
    super.initState();
    _pairingManager = widget.pairingManager ??
        PairingManager(
          secureStorage: ref.read(secureStorageServiceProvider),
          databaseService: ref.read(databaseServiceProvider),
        );
    final alreadyPaired = ref.read(trustedDevicesProvider).isNotEmpty ||
        ref.read(activeDeviceProvider).valueOrNull != null;
    if (!alreadyPaired && widget.testQrStream != null) {
      _testQrSub = widget.testQrStream!.listen(_handleScannedQrString);
    }
    if (!alreadyPaired && widget.requestCameraPermissionOnInit) {
      _checkAndRequestCameraPermission();
    }
  }

  @override
  void dispose() {
    _testQrSub?.cancel();
    _scannerController.dispose();
    super.dispose();
  }

  Future<void> _stopScannerSafely() async {
    if (!_hasCameraPermission) return;
    try {
      await _scannerController.stop();
    } catch (_) {}
  }

  Future<void> _startScannerSafely() async {
    if (!_hasCameraPermission) return;
    try {
      await _scannerController.start();
    } catch (_) {}
  }

  Future<void> _checkAndRequestCameraPermission() async {
    final status = await Permission.camera.status;
    if (status.isGranted) {
      if (!mounted) return;
      setState(() {
        _hasCameraPermission = true;
      });
      return;
    }

    final p = context.palette;

    // Show explanation dialog in Indonesian before requesting
    if (!mounted) return;
    final proceed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text("Izin Kamera Diperlukan"),
        content: const Text(
          "SyncBoard memerlukan izin akses kamera untuk memindai kode QR dari aplikasi desktop SyncBoard secara langsung.",
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Batal"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: p.onAccent,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Izinkan"),
          ),
        ],
      ),
    );

    if (proceed == true) {
      final requested = await Permission.camera.request();
      if (!mounted) return;
      setState(() {
        _hasCameraPermission = requested.isGranted;
      });
    }
  }

  void _showFailureNotification(Object err) {
    final String title;
    final String message;

    if (err is QrExpiredException) {
      title = "Kode QR Kedaluwarsa";
      message = err.message;
    } else if (err is FormatException) {
      title = "Kode QR Tidak Valid";
      message = err.message.isNotEmpty
          ? err.message
          : "Kode QR tidak dikenali oleh SyncBoard.";
    } else if (err is PairingRejectedException) {
      title = "Pemasangan Ditolak";
      message = err.message;
    } else if (err is AlreadyPairedException) {
      title = "Sudah Terpasang";
      message = err.message;
    } else if (err is CertificateFingerprintMismatchException) {
      title = "Verifikasi Keamanan Gagal";
      message = err.toString();
    } else if (err is HostUnreachableException) {
      title = "Gagal Terhubung ke Desktop";
      message = err.toString();
    } else if (err is TimeoutException) {
      title = "Batas Waktu Pemasangan Habis";
      message = err.message ?? "Batas waktu pemasangan habis. Desktop tidak merespons.";
    } else if (err is SocketException) {
      title = "Gagal Terhubung ke Desktop";
      message = "Koneksi jaringan gagal (${err.message}). Pastikan perangkat berada di Wi-Fi yang sama.";
    } else {
      title = "Pemasangan Perangkat Gagal";
      message = err
          .toString()
          .replaceFirst('Exception: ', '')
          .replaceFirst('FormatException: ', '');
    }

    if (!mounted) return;
    setState(() {
      _isConnecting = false;
      _isSheetOpen = false;
      _errorTitle = title;
      _errorMessage = message;
    });

    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text("$title: $message"),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _handleScannedQrString(String rawData) async {
    if (_isConnecting || _isSheetOpen) return;

    setState(() {
      _isConnecting = true;
      _errorTitle = null;
      _errorMessage = null;
    });

    try {
      final json = jsonDecode(rawData);
      if (json is! Map<String, dynamic>) {
        throw const FormatException("Kode QR tidak valid (bukan JSON SyncBoard).");
      }

      final qr = QrPayload.fromJson(json);

      // Validate QR expiration
      if (qr.isExpired) {
        throw QrExpiredException("Kode QR telah kedaluwarsa. Silakan segarkan di desktop.");
      }

      final settings = ref.read(settingsProvider);

      // Pause scanner while showing bottom sheet
      await _stopScannerSafely();

      // Initiate handshake: connect, verify cert fingerprint, derive 6-digit code
      final session = await _pairingManager.initiatePairing(
        qr: qr,
        phoneDeviceName: settings.deviceName,
      );

      if (!mounted) return;
      setState(() {
        _isConnecting = false;
        _isSheetOpen = true;
      });
      _showPairingBottomSheet(session);
    } catch (e) {
      _showFailureNotification(e);
      await _startScannerSafely();
    }
  }

  Future<void> _showPairingSuccessDialog(String deviceName) async {
    final p = context.palette;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.border, width: 1),
        ),
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFF22C55E).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF22C55E),
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                "Pemasangan Perangkat Berhasil",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Text(
          "Perangkat '$deviceName' telah berhasil dipasangkan dan siap digunakan.",
          style: TextStyle(fontSize: 13, color: p.textMuted, height: 1.4),
        ),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: p.onAccent,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text("Selesai", style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  void _showPairingBottomSheet(PairingSession session) {
    final p = context.palette;
    bool isWaitingApproval = false;

    showModalBottomSheet(
      context: context,
      backgroundColor: p.surface,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: p.border, width: 1),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => PopScope(
          canPop: false,
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: p.tile,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: p.border, width: 1),
                    ),
                    child: Icon(Icons.verified_user_outlined, color: p.accent, size: 28),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    "Konfirmasi Pemasangan",
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: p.text),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "Desktop: ${session.qrPayload.deviceName} (${session.connectedHost}:${session.qrPayload.port})",
                    style: TextStyle(fontSize: 13, color: p.textMuted),
                  ),
                  const SizedBox(height: 20),

                  // Verification Code Card matching Desktop QRDialog
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 20),
                    decoration: BoxDecoration(
                      color: p.surfaceInset,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: p.border, width: 1),
                    ),
                    child: Column(
                      children: [
                        Text(
                          "KODE VERIFIKASI IDENTIK",
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            color: p.accent,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          session.verificationCode,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 4,
                            color: p.text,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          isWaitingApproval
                              ? "Menunggu persetujuan di layar desktop Anda..."
                              : "Pastikan kode 6-digit di atas persis sama dengan yang tampil di layar desktop Anda.",
                          style: TextStyle(fontSize: 11, color: p.textMuted),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Action Buttons: Batal vs Pasangkan
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            backgroundColor: p.dangerBg,
                            foregroundColor: p.dangerText,
                            side: BorderSide(color: p.dangerBorder, width: 1),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: isWaitingApproval
                              ? null
                              : () async {
                                  _pairingManager.cancelPairing(session);
                                  Navigator.pop(ctx);
                                  if (mounted) {
                                    setState(() {
                                      _isConnecting = false;
                                      _isSheetOpen = false;
                                    });
                                  }
                                  await _startScannerSafely();
                                },
                          child: const Text("Batal", style: TextStyle(fontWeight: FontWeight.w600)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.accent,
                            foregroundColor: p.onAccent,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: isWaitingApproval
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.maybeOf(context);
                                  setSheetState(() {
                                    isWaitingApproval = true;
                                  });
                                  try {
                                    // Await desktop approval (user presses "Izinkan" on desktop)
                                    final pairedDevice =
                                        await _pairingManager.awaitDesktopApproval(session);

                                    if (mounted) {
                                      setState(() {
                                        _isCompletingPairing = true;
                                      });
                                    }

                                    ref.read(trustedDevicesProvider.notifier).addDevice(pairedDevice);
                                    ref.read(activeDeviceProvider.notifier).setDevice(pairedDevice);
                                    ref.read(connectionManagerProvider).connectToDevice(pairedDevice);

                                    if (!mounted) return;
                                    if (ctx.mounted && Navigator.of(ctx).canPop()) {
                                      Navigator.pop(ctx);
                                    }

                                    await _showPairingSuccessDialog(pairedDevice.name);
                                    if (!mounted) return;

                                    setState(() {
                                      _isConnecting = false;
                                      _isSheetOpen = false;
                                    });

                                    final router = GoRouter.maybeOf(context);
                                    if (router != null && router.canPop()) {
                                      router.pop();
                                    } else if (Navigator.of(context).canPop()) {
                                      Navigator.of(context).pop();
                                    }

                                    messenger?.hideCurrentSnackBar();
                                    messenger?.showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          "Pemasangan perangkat berhasil: ${pairedDevice.name}",
                                        ),
                                      ),
                                    );
                                  } catch (err) {
                                    if (!mounted) return;
                                    if (ctx.mounted && Navigator.of(ctx).canPop()) {
                                      Navigator.pop(ctx);
                                    }
                                    _showFailureNotification(err);
                                    await _startScannerSafely();
                                  }
                                },
                          child: isWaitingApproval
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: p.onAccent,
                                  ),
                                )
                              : const Text("Pasangkan", style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final trustedDevices = ref.watch(trustedDevicesProvider);
    final activeDevice = ref.watch(activeDeviceProvider).valueOrNull;
    final alreadyPaired = (trustedDevices.isNotEmpty || activeDevice != null) && !_isCompletingPairing;

    if (alreadyPaired) {
      return Scaffold(
        backgroundColor: p.chatBg,
        appBar: AppBar(
          title: const Text("Pasangkan Perangkat"),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: p.tile,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: p.border, width: 1),
                  ),
                  child: Icon(Icons.qr_code_2_rounded, color: p.iconMuted, size: 32),
                ),
                const SizedBox(height: 16),
                Text(
                  "Perangkat Sudah Terhubung",
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.text),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  "Hanya 1 perangkat yang dapat terhubung sekaligus. Putuskan perangkat di menu Perangkat untuk memindai QR baru.",
                  style: TextStyle(fontSize: 13, color: p.textMuted, height: 1.45),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: p.onAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    if (GoRouter.maybeOf(context) != null) {
                      context.go('/perangkat');
                    } else if (Navigator.of(context).canPop()) {
                      Navigator.of(context).pop();
                    }
                  },
                  child: const Text("Buka Menu Perangkat", style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text("Pasangkan Perangkat"),
        actions: [
          IconButton(
            tooltip: "Nyalakan Flash",
            icon: const Icon(Icons.flash_on_rounded),
            onPressed: () => _scannerController.toggleTorch(),
          ),
          IconButton(
            tooltip: "Putar Kamera",
            icon: const Icon(Icons.cameraswitch_rounded),
            onPressed: () => _scannerController.switchCamera(),
          ),
        ],
      ),
      body: Stack(
        alignment: Alignment.center,
        children: [
          if (_hasCameraPermission)
            MobileScanner(
              controller: _scannerController,
              onDetect: (capture) {
                final barcodes = capture.barcodes;
                for (final barcode in barcodes) {
                  if (barcode.rawValue != null) {
                    _handleScannedQrString(barcode.rawValue!);
                    break;
                  }
                }
              },
            )
          else
            Container(
              color: const Color(0xFF1A1A1A),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.camera_alt_outlined, color: Colors.white54, size: 54),
                  const SizedBox(height: 12),
                  const Text(
                    "Kamera Tidak Aktif",
                    style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    "Tekan tombol di bawah untuk memberikan izin akses kamera.",
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                    onPressed: _checkAndRequestCameraPermission,
                    child: const Text("Minta Izin Kamera"),
                  ),
                ],
              ),
            ),

          // Scan Frame Reticle
          Container(
            width: 260,
            height: 260,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: p.accent, width: 3),
            ),
            child: Center(
              child: _isConnecting
                  ? CircularProgressIndicator(color: p.accent)
                  : null,
            ),
          ),

          // Floating Failure Notification Banner (for invalid/expired QR & pairing failures)
          if (_errorMessage != null)
            Positioned(
              top: 16,
              left: 16,
              right: 16,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.dangerBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.dangerBorder, width: 1),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline_rounded, color: p.dangerText, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_errorTitle != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: Text(
                                _errorTitle!,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: p.dangerText,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          Text(
                            _errorMessage!,
                            style: TextStyle(
                              fontSize: 12,
                              color: p.dangerText,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      icon: Icon(Icons.close_rounded, color: p.dangerText, size: 18),
                      onPressed: () {
                        setState(() {
                          _errorTitle = null;
                          _errorMessage = null;
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),

          // Text Instruction
          Positioned(
            bottom: 32,
            left: 20,
            right: 20,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                "Arahkan kamera ke kode QR yang tampil di desktop SyncBoard",
                style: TextStyle(color: Colors.white, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
