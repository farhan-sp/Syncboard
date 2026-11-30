import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../core/connection/connection_provider.dart';
import '../../core/db/models.dart';
import '../../core/share/share_receiver_service.dart';
import '../../core/transfers/transfers_provider.dart';
import '../../shared/theme/app_theme.dart';

class ShareConfirmationDialog extends ConsumerStatefulWidget {
  final SharedContent content;

  const ShareConfirmationDialog({super.key, required this.content});

  @override
  ConsumerState<ShareConfirmationDialog> createState() => _ShareConfirmationDialogState();
}

class _ShareConfirmationDialogState extends ConsumerState<ShareConfirmationDialog> {
  DeviceItem? _selectedDevice;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _selectedDevice = ref.read(activeDeviceProvider).valueOrNull;
  }

  DeviceItem? _resolveTargetDevice(
    List<DeviceItem> trustedDevices,
    DeviceItem? activeDevice,
  ) {
    if (trustedDevices.isEmpty) return _selectedDevice ?? activeDevice;
    final candidate = _selectedDevice ?? activeDevice;
    if (candidate != null && trustedDevices.any((d) => d.deviceId == candidate.deviceId)) {
      return trustedDevices.firstWhere((d) => d.deviceId == candidate.deviceId);
    }
    return trustedDevices.first;
  }

  Future<void> _handleConfirmSend() async {
    final trustedDevices = ref.read(trustedDevicesProvider);
    final activeDevice = ref.read(activeDeviceProvider).valueOrNull;
    final device = _resolveTargetDevice(trustedDevices, activeDevice);
    if (device == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Pilih perangkat desktop tujuan terlebih dahulu.")),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      final notifier = ref.read(transfersProvider.notifier);

      if (widget.content.type == SharedContentType.text || widget.content.type == SharedContentType.link) {
        if (widget.content.text != null) {
          final sent = await notifier.sendText(
            widget.content.text!,
            targetDeviceId: device.deviceId,
          );
          if (sent.status != TransferStatus.done) {
            throw StateError("Pengiriman teks ke ${device.name} gagal (${sent.status.label}).");
          }
        }
      } else if (widget.content.files.isNotEmpty) {
        if (widget.content.text != null && widget.content.text!.isNotEmpty) {
          final sentText = await notifier.sendText(
            widget.content.text!,
            targetDeviceId: device.deviceId,
          );
          if (sentText.status != TransferStatus.done) {
            throw StateError("Pengiriman teks pendamping gagal (${sentText.status.label}).");
          }
        }
        for (final file in widget.content.files) {
          final sentFile = await notifier.sendFile(
            file,
            targetDeviceId: device.deviceId,
            isPhoto: widget.content.type == SharedContentType.photo,
          );
          if (sentFile.status != TransferStatus.done) {
            throw StateError(
              "Pengiriman '${p.basename(file.path)}' ${sentFile.status.label.toLowerCase()}.",
            );
          }
        }
      }

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Berhasil mengirim konten ke ${device.name}!")),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Gagal mengirim konten: $e")),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final trustedDevices = ref.watch(trustedDevicesProvider);
    final activeDevice = ref.watch(activeDeviceProvider).valueOrNull;

    final targetDevice = _resolveTargetDevice(trustedDevices, activeDevice);

    return AlertDialog(
      backgroundColor: pal.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: pal.border, width: 1),
      ),
      title: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: pal.tile,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: pal.border, width: 1),
            ),
            child: Icon(Icons.share_rounded, color: pal.accent, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              "Kirim Konten Berbagi",
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: pal.text),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Konten yang akan dikirim:",
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: pal.textMuted),
            ),
            const SizedBox(height: 8),

            // Content Preview Box
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: pal.surfaceInset,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: pal.border, width: 1),
              ),
              child: _buildContentPreview(pal),
            ),

            const SizedBox(height: 16),

            // Target Device Selector
            Text(
              "Pilih Desktop Tujuan:",
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: pal.textMuted),
            ),
            const SizedBox(height: 8),

            if (trustedDevices.isEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: pal.surfaceInset,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: pal.border, width: 1),
                ),
                child: Text(
                  "Belum ada desktop terpasang. Silakan buka aplikasi dan pasangkan perangkat terlebih dahulu.",
                  style: TextStyle(fontSize: 12, color: pal.textMuted),
                ),
              )
            else
              DropdownButtonFormField<DeviceItem>(
                initialValue: targetDevice,
                dropdownColor: pal.surface,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: pal.surfaceInset,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: pal.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: pal.accent, width: 1.5),
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  isDense: true,
                ),
                items: trustedDevices.map((dev) {
                  return DropdownMenuItem<DeviceItem>(
                    value: dev,
                    child: Text(
                      "${dev.name} (${dev.lastHost})",
                      style: TextStyle(fontSize: 13, color: pal.text),
                    ),
                  );
                }).toList(),
                onChanged: (dev) => setState(() => _selectedDevice = dev),
              ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _isSending ? null : () => Navigator.pop(context),
          child: const Text("Batal"),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: pal.accent,
            foregroundColor: pal.onAccent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: (_isSending || targetDevice == null) ? null : _handleConfirmSend,
          child: _isSending
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: pal.onAccent),
                )
              : const Text("Kirim ke Desktop"),
        ),
      ],
    );
  }

  Widget _buildContentPreview(SyncBoardPalette pal) {
    switch (widget.content.type) {
      case SharedContentType.text:
      case SharedContentType.link:
        return Text(
          widget.content.text ?? '',
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            color: widget.content.type == SharedContentType.link ? pal.accent : pal.text,
          ),
        );

      case SharedContentType.photo:
      case SharedContentType.file:
        if (widget.content.files.isEmpty) {
          return Text(
            "Tidak ada berkas yang dipilih",
            style: TextStyle(fontSize: 13, color: pal.textMuted),
          );
        }
        final firstFile = widget.content.files.first;
        final count = widget.content.files.length;
        return Row(
          children: [
            Icon(
              widget.content.type == SharedContentType.photo
                  ? Icons.image_outlined
                  : Icons.description_outlined,
              color: pal.accent,
              size: 26,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.basename(firstFile.path),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                      color: pal.text,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (count > 1)
                    Text(
                      "+ ${count - 1} berkas lainnya",
                      style: TextStyle(fontSize: 11, color: pal.textMuted),
                    ),
                ],
              ),
            ),
          ],
        );
    }
  }
}
