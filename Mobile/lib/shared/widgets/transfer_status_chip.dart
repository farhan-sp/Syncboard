import 'package:flutter/material.dart';
import '../../core/db/models.dart';
import '../theme/app_theme.dart';

class TransferStatusChip extends StatelessWidget {
  final TransferStatus status;
  final bool compact;

  const TransferStatusChip({
    super.key,
    required this.status,
    this.compact = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    final (Color bg, Color fg, Color? borderColor, IconData icon) = switch (status) {
      TransferStatus.waiting => (
          p.control,
          p.textMuted,
          p.controlBorder,
          Icons.schedule_rounded,
        ),
      TransferStatus.sending => (
          p.accentTintBg,
          p.accentTintText,
          p.accentTintBg.withValues(alpha: 0.4),
          Icons.sync_rounded,
        ),
      TransferStatus.done => (
          p.accentTintBg,
          p.accentTintText,
          p.accentTintBg.withValues(alpha: 0.4),
          Icons.check_circle_outline_rounded,
        ),
      TransferStatus.cancelled => (
          p.control,
          p.textMuted,
          p.controlBorder,
          Icons.cancel_outlined,
        ),
      TransferStatus.failed => (
          p.dangerBg,
          p.dangerText,
          p.dangerBorder,
          Icons.error_outline_rounded,
        ),
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: borderColor != null ? Border.all(color: borderColor, width: 1) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: compact ? 12 : 14, color: fg),
          const SizedBox(width: 4),
          Text(
            status.label,
            style: TextStyle(
              color: fg,
              fontSize: compact ? 11 : 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
