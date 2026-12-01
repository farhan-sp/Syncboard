import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as path;
import '../../core/connection/connection_provider.dart';
import '../../core/transfers/file_transfer_manager.dart';
import '../../core/transfers/transfers_provider.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/chat_bubble.dart';
import '../../shared/widgets/desktop_send_icon.dart';

class _PendingAttachment {
  final File file;
  final bool isPhoto;

  const _PendingAttachment({required this.file, required this.isPhoto});

  String get name => path.basename(file.path);
}

class KirimScreen extends ConsumerStatefulWidget {
  const KirimScreen({super.key});

  @override
  ConsumerState<KirimScreen> createState() => _KirimScreenState();
}

class _KirimScreenState extends ConsumerState<KirimScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<_PendingAttachment> _pendingAttachments = [];
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _textController.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    final hasNow = _textController.text.isNotEmpty;
    if (hasNow != _hasText) {
      setState(() => _hasText = hasNow);
    }
  }

  @override
  void dispose() {
    _textController.removeListener(_onTextChanged);
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _handleSend() async {
    final text = _textController.text;
    final hasText = text.isNotEmpty;
    final hasFiles = _pendingAttachments.isNotEmpty;
    if (!hasText && !hasFiles) return;

    final activeDevice = ref.read(activeDeviceProvider).valueOrNull;
    final connectionStatus = ref.read(connectionStatusProvider);
    final isConnected = connectionStatus == ConnectionStatus.connected && activeDevice != null;

    if (!isConnected) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Belum ada perangkat yang terhubung.")),
        );
      }
      return;
    }

    final filesToSend = List<_PendingAttachment>.from(_pendingAttachments);
    if (filesToSend.isNotEmpty) {
      setState(() => _pendingAttachments.clear());
    }
    if (hasText) {
      _textController.clear();
    }

    if (hasText) {
      await ref.read(transfersProvider.notifier).sendText(
            text,
            targetDeviceId: activeDevice.deviceId,
          );
    }

    for (final att in filesToSend) {
      try {
        await ref.read(transfersProvider.notifier).sendFile(
              att.file,
              targetDeviceId: activeDevice.deviceId,
              isPhoto: att.isPhoto,
            );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Gagal mengirim ${att.name}: $e")),
          );
        }
      }
    }

    Future.delayed(const Duration(milliseconds: 100), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _pickPhotos() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
      );

      if (result != null && result.files.isNotEmpty) {
        final added = result.files
            .where((f) => f.path != null)
            .map((f) => _PendingAttachment(file: File(f.path!), isPhoto: true))
            .toList();
        if (added.isNotEmpty && mounted) {
          setState(() => _pendingAttachments.addAll(added));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Gagal memilih foto: $e")),
        );
      }
    }
  }

  Future<void> _pickDocuments() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: true,
      );

      if (result != null && result.files.isNotEmpty) {
        final added = result.files
            .where((f) => f.path != null)
            .map((f) => _PendingAttachment(file: File(f.path!), isPhoto: false))
            .toList();
        if (added.isNotEmpty && mounted) {
          setState(() => _pendingAttachments.addAll(added));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Gagal memilih berkas: $e")),
        );
      }
    }
  }

  void _showAttachmentSheet() {
    final p = context.palette;

    showModalBottomSheet(
      context: context,
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: p.border, width: 1),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  "Kirim Berkas ke Desktop",
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: p.text),
                ),
              ),
              const SizedBox(height: 14),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                leading: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: p.tile,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border, width: 1),
                  ),
                  child: Icon(Icons.photo_library_outlined, color: p.accent, size: 22),
                ),
                title: Text("Pilih Foto & Gambar", style: TextStyle(fontWeight: FontWeight.w600, color: p.text)),
                subtitle: Text("Kirim gambar resolusi asli tanpa kompresi", style: TextStyle(fontSize: 12, color: p.textMuted)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickPhotos();
                },
              ),
              const SizedBox(height: 4),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                leading: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: p.tile,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border, width: 1),
                  ),
                  child: Icon(Icons.description_outlined, color: p.textSecondary, size: 22),
                ),
                title: Text("Pilih Dokumen & Berkas", style: TextStyle(fontWeight: FontWeight.w600, color: p.text)),
                subtitle: Text("PDF, ZIP, berkas kerja tanpa batasan ukuran", style: TextStyle(fontSize: 12, color: p.textMuted)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickDocuments();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final activeDevice = ref.watch(activeDeviceProvider).valueOrNull;
    final trustedDevices = ref.watch(trustedDevicesProvider);
    final connectionStatus = ref.watch(connectionStatusProvider);
    final transfers = ref.watch(transfersProvider);

    final isConnected = connectionStatus == ConnectionStatus.connected && activeDevice != null;
    final hasPairedDevice = activeDevice != null || trustedDevices.isNotEmpty;
    final isDark = p.brightness == Brightness.dark;
    final statusDotColor = isConnected
        ? const Color(0xFF22C55E)
        : (connectionStatus == ConnectionStatus.connecting
            ? p.textMuted
            : p.iconMuted);
    final statusTextColor = isConnected
        ? (isDark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A))
        : p.textMuted;

    return Scaffold(
      backgroundColor: p.chatBg,
      appBar: AppBar(
        title: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            activeDevice?.name ?? "SyncBoard",
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: p.text,
              letterSpacing: -0.2,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Center(
              child: Tooltip(
                message: "Perangkat",
                child: InkWell(
                  onTap: () => context.go('/perangkat'),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.devices_rounded,
                          size: 21,
                          color: p.textSecondary,
                        ),
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: statusDotColor,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              isConnected
                                  ? ConnectionStatus.connected.label
                                  : connectionStatus.label,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: isConnected ? FontWeight.w600 : FontWeight.w500,
                                color: statusTextColor,
                                height: 1.1,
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
          ),
        ],
      ),
      body: Column(
        children: [
          if (!isConnected)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: p.surfaceInset,
                border: Border(bottom: BorderSide(color: p.divider, width: 1)),
              ),
              child: Row(
                children: [
                  Icon(Icons.wifi_off_rounded, color: p.iconMuted, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      hasPairedDevice
                          ? "Menghubungkan ulang ke ${activeDevice?.name ?? trustedDevices.first.name}..."
                          : "Belum ada perangkat yang terhubung",
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => hasPairedDevice
                        ? context.go('/perangkat')
                        : context.push('/pasangkan'),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: p.control,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.controlBorder, width: 1),
                      ),
                      child: Text(
                        hasPairedDevice ? "Perangkat" : "Pasangkan",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: p.accent,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Chat bubbles list or Desktop-aligned empty state
          Expanded(
            child: transfers.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: p.surface,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: p.border, width: 1),
                            ),
                            child: Center(
                              child: DesktopSendIcon(size: 28, color: p.textMuted),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            "Mulai Kirim",
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: p.text,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            "Ketik pesan teks, tempel tautan, atau lampirkan berkas untuk langsung mengirimkannya ke desktop.",
                            style: TextStyle(fontSize: 12, color: p.textMuted, height: 1.45),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    itemCount: transfers.length,
                    itemBuilder: (context, index) {
                      final item = transfers[index];
                      return ChatBubble(
                        transfer: item,
                        onRetry: () => ref.read(transfersProvider.notifier).retry(item.id),
                        onCancel: () => ref.read(transfersProvider.notifier).cancel(item.id),
                        onOpenFile: item.savedPath != null
                            ? () async {
                                try {
                                  await FileTransferManager.openFileSafely(item.savedPath!);
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text("Gagal membuka berkas: $e")),
                                    );
                                  }
                                }
                              }
                            : null,
                        onSaveFile: item.savedPath != null
                            ? () {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text("Berkas tersimpan di: ${item.savedPath}")),
                                );
                              }
                            : null,
                      );
                    },
                  ),
          ),

          // Pending Attached Files Preview
          if (_pendingAttachments.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: p.surface,
                border: Border(top: BorderSide(color: p.divider, width: 1)),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (int i = 0; i < _pendingAttachments.length; i++)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: p.surfaceInset,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.border, width: 1),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _pendingAttachments[i].isPhoto
                                ? Icons.image_outlined
                                : Icons.description_outlined,
                            size: 15,
                            color: p.accent,
                          ),
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: Text(
                              _pendingAttachments[i].name,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontFamily: 'monospace',
                                color: p.text,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          InkWell(
                            onTap: () => setState(() => _pendingAttachments.removeAt(i)),
                            borderRadius: BorderRadius.circular(999),
                            child: Icon(Icons.close_rounded, size: 15, color: p.textMuted),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),

          // Bottom Input Bar (matches Desktop Kirim bottom dock)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: p.surface,
              border: Border(
                top: BorderSide(color: p.divider, width: 1),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: p.surfaceInset,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: p.border, width: 1),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.attach_file_rounded, size: 20),
                      color: p.textSecondary,
                      tooltip: "Lampirkan Berkas atau Foto",
                      onPressed: _showAttachmentSheet,
                    ),
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        minLines: 1,
                        maxLines: 4,
                        style: TextStyle(color: p.text, fontSize: 14),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _handleSend(),
                        decoration: InputDecoration(
                          hintText: "Kirim pesan, tautan atau file",
                          hintStyle: TextStyle(color: p.textMuted, fontSize: 13),
                          filled: false,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2, right: 2),
                      child: IconButton.filled(
                        onPressed: (_hasText || _pendingAttachments.isNotEmpty)
                            ? _handleSend
                            : null,
                        style: IconButton.styleFrom(
                          backgroundColor: p.accent,
                          foregroundColor: p.onAccent,
                          disabledBackgroundColor: p.accent.withValues(alpha: 0.35),
                          disabledForegroundColor: p.onAccent.withValues(alpha: 0.6),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const DesktopSendIcon(size: 18),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
