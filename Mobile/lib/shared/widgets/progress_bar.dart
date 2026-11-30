import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class SyncProgressBar extends StatelessWidget {
  final double progress; // 0.0 to 1.0
  final String? label;
  final bool onNeutralFill;

  const SyncProgressBar({
    super.key,
    required this.progress,
    this.label,
    this.onNeutralFill = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final clamped = progress.clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label!,
                style: TextStyle(
                  fontSize: 11,
                  color: onNeutralFill ? p.neutralFillText.withValues(alpha: 0.75) : p.textMuted,
                ),
              ),
              Text(
                "${(clamped * 100).toInt()}%",
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: p.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: clamped,
            minHeight: 5,
            backgroundColor: onNeutralFill
                ? Colors.black.withValues(alpha: 0.14)
                : p.progressTrack,
            valueColor: AlwaysStoppedAnimation<Color>(p.accent),
          ),
        ),
      ],
    );
  }
}
