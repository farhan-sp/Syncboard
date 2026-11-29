import 'package:flutter/widgets.dart';

/// Vector painter matching the Lucide `Send` paper-plane icon used on the
/// Desktop SyncBoard `Kirim` tab (`24x24` viewBox, 2px rounded strokes).
class DesktopSendIcon extends StatelessWidget {
  final double? size;
  final Color? color;
  final double strokeWidth;

  const DesktopSendIcon({
    super.key,
    this.size,
    this.color,
    this.strokeWidth = 2.0,
  });

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final resolvedSize = size ?? iconTheme.size ?? 24.0;
    final resolvedColor = color ?? iconTheme.color ?? const Color(0xFF000000);

    return Semantics(
      excludeSemantics: true,
      child: SizedBox(
        width: resolvedSize,
        height: resolvedSize,
        child: CustomPaint(
          painter: _DesktopSendIconPainter(
            color: resolvedColor,
            strokeWidth: strokeWidth,
          ),
        ),
      ),
    );
  }
}

class _DesktopSendIconPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;

  const _DesktopSendIconPainter({
    required this.color,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24.0;
    canvas.save();
    canvas.scale(scale, size.height / 24.0);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final planePath = Path()
      ..moveTo(14.536, 21.686)
      ..arcToPoint(
        const Offset(15.473, 21.662),
        radius: const Radius.circular(0.5),
        largeArc: false,
        clockwise: false,
      )
      ..lineTo(21.973, 2.662)
      ..arcToPoint(
        const Offset(21.338, 2.027),
        radius: const Radius.circular(0.496),
        largeArc: false,
        clockwise: false,
      )
      ..lineTo(2.338, 8.527)
      ..arcToPoint(
        const Offset(2.314, 9.464),
        radius: const Radius.circular(0.5),
        largeArc: false,
        clockwise: false,
      )
      ..lineTo(10.244, 12.644)
      ..arcToPoint(
        const Offset(11.356, 13.754),
        radius: const Radius.circular(2.0),
        largeArc: false,
        clockwise: true,
      )
      ..close();

    final foldPath = Path()
      ..moveTo(21.854, 2.147)
      ..lineTo(10.914, 13.086);

    canvas.drawPath(planePath, paint);
    canvas.drawPath(foldPath, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DesktopSendIconPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
  }
}
