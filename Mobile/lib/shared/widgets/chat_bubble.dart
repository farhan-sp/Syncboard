import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/db/models.dart';
import '../theme/app_theme.dart';
import 'progress_bar.dart';
import 'transfer_status_chip.dart';

class ChatBubble extends StatelessWidget {
  final TransferItem transfer;
  final VoidCallback? onCopy;
  final VoidCallback? onSaveFile;
  final VoidCallback? onOpenFile;
  final VoidCallback? onRetry;
  final VoidCallback? onCancel;

  const ChatBubble({
    super.key,
    required this.transfer,
    this.onCopy,
    this.onSaveFile,
    this.onOpenFile,
    this.onRetry,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isOutgoing = transfer.direction == TransferDirection.outgoing;
    final isDark = p.brightness == Brightness.dark;

    final bubbleBg = isOutgoing ? p.neutralFillBg : p.surface;
    final bubbleTextColor = isOutgoing ? p.neutralFillText : p.text;
    final dividerColor = isOutgoing
        ? p.neutralFillText.withValues(alpha: 0.15)
        : p.divider;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 14),
      child: Column(
        crossAxisAlignment:
            isOutgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          // Top metadata row (matches Desktop ChatBubble)
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 4, bottom: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isOutgoing ? "Ponsel Ini" : "Desktop",
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _formatTime(transfer.createdAt),
                  style: TextStyle(fontSize: 11, color: p.textMuted),
                ),
                const SizedBox(width: 8),
                TransferStatusChip(status: transfer.status, compact: true),
              ],
            ),
          ),

          // Bubble Container
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.84,
            ),
            decoration: BoxDecoration(
              color: bubbleBg,
              borderRadius: BorderRadius.circular(16),
              border: isOutgoing ? null : Border.all(color: p.border, width: 1),
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildContent(context, p, isOutgoing, isDark, bubbleTextColor, dividerColor),

                // Streaming Progress Bar
                if (transfer.status == TransferStatus.sending) ...[
                  const SizedBox(height: 10),
                  SyncProgressBar(
                    progress: transfer.progress,
                    label: "Mengalirkan data...",
                    onNeutralFill: isOutgoing,
                  ),
                ],

                // Actions footer
                if (_hasActions) ...[
                  const SizedBox(height: 10),
                  Container(height: 1, color: dividerColor),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _buildActionButtons(context, p, isOutgoing),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  bool get _hasActions {
    if (transfer.textBody != null) return true;
    if ((transfer.kind == TransferKind.file || transfer.kind == TransferKind.photo) &&
        transfer.status == TransferStatus.done &&
        (onOpenFile != null || onSaveFile != null)) {
      return true;
    }
    if ((transfer.status == TransferStatus.failed ||
            transfer.status == TransferStatus.cancelled) &&
        onRetry != null) {
      return true;
    }
    if ((transfer.status == TransferStatus.waiting ||
            transfer.status == TransferStatus.sending) &&
        onCancel != null) {
      return true;
    }
    return false;
  }

  Widget _buildContent(
    BuildContext context,
    SyncBoardPalette p,
    bool isOutgoing,
    bool isDark,
    Color bubbleTextColor,
    Color dividerColor,
  ) {
    switch (transfer.kind) {
      case TransferKind.text:
      case TransferKind.link:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              transfer.textBody ?? '',
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: bubbleTextColor,
              ),
            ),
            if (transfer.kind == TransferKind.link) ...[
              const SizedBox(height: 8),
              Container(height: 1, color: dividerColor),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.open_in_new_rounded,
                    size: 14,
                    color: isOutgoing ? p.neutralFillText : p.accent,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    "Tautan Web",
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isOutgoing ? p.neutralFillText : p.accent,
                    ),
                  ),
                ],
              ),
            ],
          ],
        );

      case TransferKind.photo:
      case TransferKind.file:
        final tileBg = isOutgoing
            ? Colors.black.withValues(alpha: isDark ? 0.14 : 0.08)
            : p.tile;

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: tileBg,
                borderRadius: BorderRadius.circular(12),
                border: isOutgoing ? null : Border.all(color: p.border, width: 1),
              ),
              child: Icon(
                transfer.kind == TransferKind.photo
                    ? Icons.image_outlined
                    : Icons.description_outlined,
                color: isOutgoing ? p.neutralFillText : p.accent,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    transfer.fileName ?? 'Berkas',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                      color: bubbleTextColor,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (transfer.fileSize != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      _formatFileSize(transfer.fileSize!),
                      style: TextStyle(
                        fontSize: 12,
                        color: isOutgoing
                            ? p.neutralFillText.withValues(alpha: 0.75)
                            : p.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
    }
  }

  Widget _buildActionButtons(
    BuildContext context,
    SyncBoardPalette p,
    bool isOutgoing,
  ) {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        if (transfer.textBody != null)
          _ActionPillButton(
            icon: Icons.copy_rounded,
            label: "Salin",
            onNeutralFill: isOutgoing,
            onTap: onCopy ??
                () {
                  Clipboard.setData(ClipboardData(text: transfer.textBody!));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Teks berhasil disalin ke papan klip"),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
          ),
        if (transfer.kind == TransferKind.file || transfer.kind == TransferKind.photo) ...[
          if (transfer.status == TransferStatus.done && onOpenFile != null)
            _ActionPillButton(
              icon: Icons.open_in_new_rounded,
              label: "Buka File",
              accentIcon: !isOutgoing,
              onNeutralFill: isOutgoing,
              onTap: onOpenFile!,
            ),
          if (transfer.status == TransferStatus.done && onSaveFile != null)
            _ActionPillButton(
              icon: Icons.folder_open_rounded,
              label: "Lokasi File",
              accentIcon: !isOutgoing,
              onNeutralFill: isOutgoing,
              onTap: onSaveFile!,
            ),
        ],
        if ((transfer.status == TransferStatus.failed ||
                transfer.status == TransferStatus.cancelled) &&
            onRetry != null)
          _ActionPillButton(
            icon: Icons.refresh_rounded,
            label: "Coba Lagi",
            accentText: true,
            onTap: onRetry!,
          ),
        if ((transfer.status == TransferStatus.waiting ||
                transfer.status == TransferStatus.sending) &&
            onCancel != null)
          _ActionPillButton(
            icon: Icons.close_rounded,
            label: "Batal",
            isDestructive: true,
            onTap: onCancel!,
          ),
      ],
    );
  }

  String _formatTime(DateTime dt) {
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return "$hour:$minute";
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return "$bytes B";
    if (bytes < 1024 * 1024) return "${(bytes / 1024).toStringAsFixed(1)} KB";
    if (bytes < 1024 * 1024 * 1024) {
      return "${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB";
    }
    return "${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB";
  }
}

class _ActionPillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;
  final bool onNeutralFill;
  final bool accentIcon;
  final bool accentText;

  const _ActionPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
    this.onNeutralFill = false,
    this.accentIcon = false,
    this.accentText = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    final Color bg;
    final Color? borderColor;
    final Color textColor;
    final Color iconColor;

    if (isDestructive) {
      bg = p.dangerBg;
      borderColor = p.dangerBorder;
      textColor = p.dangerText;
      iconColor = p.dangerText;
    } else if (onNeutralFill) {
      bg = Colors.black.withValues(alpha: 0.10);
      borderColor = null;
      textColor = p.neutralFillText;
      iconColor = p.neutralFillText;
    } else {
      bg = p.control;
      borderColor = p.controlBorder;
      textColor = accentText ? p.accent : p.textSecondary;
      iconColor = (accentIcon || accentText) ? p.accent : p.textSecondary;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            border: borderColor != null ? Border.all(color: borderColor, width: 1) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: iconColor),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: textColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
