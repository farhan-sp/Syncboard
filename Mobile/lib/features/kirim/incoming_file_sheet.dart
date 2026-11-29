import 'dart:collection';
import 'package:flutter/material.dart';
import '../../core/db/models.dart';
import '../../core/protocol/protocol_models.dart';
import '../../core/transfers/file_transfer_manager.dart';
import '../../shared/theme/app_theme.dart';

/// Displays the incoming file confirmation pop-up dialog and returns whether
/// the user accepted (`true`) or rejected (`false`) the file offer.
Future<bool> showIncomingFileConfirmationDialog({
  required BuildContext context,
  required FileOfferMessage offer,
  required String senderDeviceName,
  required String saveLocation,
  VoidCallback? onPickLocation,
}) async {
  final p = context.palette;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (ctx) => PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: p.surface,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: p.border, width: 1),
        ),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: IncomingFileSheet(
            offer: offer,
            senderDeviceName: senderDeviceName,
            saveLocation: saveLocation,
            onDecision: (accepted) {
              if (Navigator.of(ctx).canPop()) {
                Navigator.of(ctx).pop(accepted);
              }
            },
            onPickLocation: onPickLocation ??
                () {
                  ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
                    const SnackBar(
                      content: Text("Dapat diubah di tab Pengaturan"),
                    ),
                  );
                },
          ),
        ),
      ),
    ),
  );
  return result ?? false;
}

/// Serializes incoming file offers in a FIFO queue so multiple desktop offers
/// display cleanly one pop-up at a time without stacking or dropping decisions.
class IncomingFileOfferCoordinator {
  final Queue<IncomingFileOfferEvent> _queue = Queue<IncomingFileOfferEvent>();
  bool _isShowingDialog = false;

  Future<void> enqueue({
    required IncomingFileOfferEvent event,
    required SettingsData Function() readSettings,
    required BuildContext? Function() getNavigatorContext,
    VoidCallback? onPickLocation,
  }) async {
    final settings = readSettings();
    if (!settings.requireFileConfirmation) {
      if (!event.decisionCompleter.isCompleted) {
        event.decisionCompleter.complete(true);
      }
      return;
    }

    _queue.add(event);
    if (_isShowingDialog) return;

    await _drainQueue(
      readSettings: readSettings,
      getNavigatorContext: getNavigatorContext,
      onPickLocation: onPickLocation,
    );
  }

  Future<void> _drainQueue({
    required SettingsData Function() readSettings,
    required BuildContext? Function() getNavigatorContext,
    VoidCallback? onPickLocation,
  }) async {
    if (_isShowingDialog) return;
    _isShowingDialog = true;
    try {
      while (_queue.isNotEmpty) {
        final current = _queue.removeFirst();
        if (current.decisionCompleter.isCompleted) continue;

        final latestSettings = readSettings();
        if (!latestSettings.requireFileConfirmation) {
          current.decisionCompleter.complete(true);
          continue;
        }

        var navContext = getNavigatorContext();
        if (navContext == null || !navContext.mounted) {
          await WidgetsBinding.instance.endOfFrame;
          navContext = getNavigatorContext();
        }

        if (navContext == null || !navContext.mounted) {
          if (!current.decisionCompleter.isCompleted) {
            current.decisionCompleter.complete(false);
          }
          continue;
        }

        try {
          final accepted = await showIncomingFileConfirmationDialog(
            context: navContext,
            offer: current.offer,
            senderDeviceName: current.senderDeviceName,
            saveLocation: latestSettings.saveFolder,
            onPickLocation: onPickLocation,
          );
          if (!current.decisionCompleter.isCompleted) {
            current.decisionCompleter.complete(accepted);
          }
        } catch (_) {
          if (!current.decisionCompleter.isCompleted) {
            current.decisionCompleter.complete(false);
          }
        }
      }
    } finally {
      _isShowingDialog = false;
    }
  }
}

class IncomingFileSheet extends StatefulWidget {
  final FileOfferMessage offer;
  final String senderDeviceName;
  final String saveLocation;
  final ValueChanged<bool> onDecision;
  final VoidCallback onPickLocation;

  const IncomingFileSheet({
    super.key,
    required this.offer,
    required this.senderDeviceName,
    required this.saveLocation,
    required this.onDecision,
    required this.onPickLocation,
  });

  @override
  State<IncomingFileSheet> createState() => _IncomingFileSheetState();
}

class _IncomingFileSheetState extends State<IncomingFileSheet> {
  bool _showSaveHint = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final offer = widget.offer;
    final isImage = offer.mime.startsWith('image/');

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: p.tile,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.border, width: 1),
                  ),
                  child: Icon(Icons.download_rounded, color: p.accent, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Konfirmasi File Masuk",
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "Dari ${widget.senderDeviceName}",
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // File Info Card (inset surface matching Desktop App.tsx)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surfaceInset,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.border, width: 1),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: p.tile,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.border, width: 1),
                    ),
                    child: Icon(
                      isImage ? Icons.image_outlined : Icons.description_outlined,
                      color: p.accent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          offer.name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'monospace',
                            color: p.text,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          "${_formatBytes(offer.size)} • ${offer.mime}",
                          style: TextStyle(fontSize: 12, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Save Location Tile
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("Lokasi Penyimpanan:", style: TextStyle(fontSize: 11, color: p.textMuted)),
                      Text(widget.saveLocation, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: p.text)),
                      if (_showSaveHint)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            "Folder unduhan dapat diubah di tab Pengaturan.",
                            style: TextStyle(fontSize: 11, color: p.accent),
                          ),
                        ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () {
                    setState(() => _showSaveHint = true);
                    widget.onPickLocation();
                  },
                  child: const Text("Ubah", style: TextStyle(fontSize: 12)),
                ),
              ],
            ),

            const SizedBox(height: 20),

            // Decision Buttons: Tolak (danger) vs Terima (accent) matching Desktop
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
                    onPressed: () => widget.onDecision(false),
                    child: const Text("Tolak", style: TextStyle(fontWeight: FontWeight.w600)),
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
                    onPressed: () => widget.onDecision(true),
                    child: const Text("Terima", style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return "$bytes B";
    if (bytes < 1024 * 1024) return "${(bytes / 1024).toStringAsFixed(1)} KB";
    if (bytes < 1024 * 1024 * 1024) {
      return "${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB";
    }
    return "${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB";
  }
}
