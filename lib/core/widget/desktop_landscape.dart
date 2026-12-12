import 'dart:math' as math;
import 'package:flutter/material.dart';

/// The illustration is independent of traffic counters and rebuilds only on a
/// connection state or size change.
class DesktopLandscape extends StatelessWidget {
  const DesktopLandscape({super.key, required this.online, required this.child});
  final bool online;
  final Widget child;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(22),
    child: Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(child: CustomPaint(painter: _Valley(online))),
        ),
        child,
      ],
    ),
  );
}

class _Valley extends CustomPainter {
  const _Valley(this.online);
  final bool online;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    final random = math.Random(24);
    final paint = Paint();
    Color tone(int dusk, int dawn) => Color(online ? dawn : dusk);
    final sky = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [tone(0xff243368, 0xff095473), tone(0xff8976ad, 0xff42b4af), tone(0xffffb38c, 0xffffdfa1)],
      stops: const [0, .38, .68],
    );
    canvas.drawRect(rect, paint..shader = sky.createShader(rect));
    paint.shader = null;
    for (var i = 0; i < 60; i++) {
      canvas.drawCircle(
        Offset(random.nextDouble() * w, random.nextDouble() * h * .36),
        .3 + random.nextDouble() * .75,
        paint..color = Colors.white.withValues(alpha: .2 + random.nextDouble() * .6),
      );
    }
    final sun = Offset(.786 * w, .343 * h);
    final radius = math.min(w * .072, h * .149);
    for (final scale in [2.4, 1.8, 1.35]) {
      canvas.drawCircle(sun, radius * scale, paint..color = const Color(0x12fff5d8));
    }
    canvas.drawCircle(sun, radius, paint..color = tone(0xffffe2bb, 0xfffff6ce));
    for (var i = 0; i < 16; i++) {
      final x = w * (.4 + random.nextDouble() * .6);
      final y = h * (.26 + random.nextDouble() * .24);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(x, y),
          width: random.nextDouble() * w * .18,
          height: 1 + random.nextDouble() * 2,
        ),
        paint..color = const Color(0x32fff3dc),
      );
    }
    void ridge(List<double> values, Color color, {bool trees = false}) {
      final path = Path()..moveTo(0, h);
      final dx = w / (values.length - 1);
      for (var i = 0; i < values.length - 1; i++) {
        final n = (dx / 3).ceil();
        for (var j = 0; j < n; j++) {
          final t = j / n;
          final x = (i + t) * dx;
          final y = h * (values[i] * (1 - t) + values[i + 1] * t) + random.nextDouble() * 3;
          path.lineTo(x, y);
          if (trees && x > w * .45 && random.nextDouble() < .55) {
            final height = (.045 + random.nextDouble() * .13) * h;
            final tree = Path();
            for (var k = 0; k < 4; k++) {
              final width = height * (.08 + k * .035);
              final top = y - height + height * .18 * k;
              tree.moveTo(x, top);
              tree.lineTo(x - width, top + .4 * height);
              tree.lineTo(x + width, top + .4 * height);
              tree.close();
            }
            canvas.drawPath(tree, paint..color = color);
            canvas.drawRect(Rect.fromLTWH(x - 1, y - height * .3, 2, height * .4), paint);
          }
        }
      }
      path
        ..lineTo(w, values.last * h)
        ..lineTo(w, h)
        ..close();
      canvas.drawPath(path, paint..color = color);
    }

    ridge([
      .68,
      .56,
      .58,
      .48,
      .54,
      .42,
      .49,
      .35,
      .47,
      .56,
      .49,
      .55,
      .44,
      .47,
      .35,
      .42,
    ], tone(0xff997999, 0xff4a9ea2));
    ridge([.7, .58, .62, .56, .47, .34, .45, .52, .62, .53, .45, .32, .43], tone(0xff585b8a, 0xff28718a));
    ridge([.62, .54, .6, .44, .52, .58, .63, .69, .61, .56, .45], tone(0xff354571, 0xff12526a));
    final lake = Rect.fromLTWH(0, h * .685, w, h * .315);
    canvas.drawRect(
      lake,
      paint
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [tone(0xfff0af9a, 0xff9fddd0), tone(0xff596c9e, 0xff2e8492)],
        ).createShader(lake),
    );
    paint.shader = null;
    for (var i = 0; i < 120; i++) {
      final x = sun.dx + (random.nextDouble() - .5) * w * .48;
      final y = h * (.69 + .31 * random.nextDouble());
      canvas.drawRect(
        Rect.fromLTWH(x, y, random.nextDouble() * w * .049, .5 + random.nextDouble()),
        paint..color = const Color(0x55ffefcd),
      );
    }
    ridge([.61, .62, .7, .62, .56, .67, .74, .83, .94, .88, .79, .69, .56], tone(0xff223458, 0xff103f53));
    ridge([.75, .71, .67, .71, .79, .84, .97, 1.04, 1.02, .92, .79], tone(0xff102340, 0xff092c3c), trees: true);
    canvas.drawRect(
      rect,
      paint
        ..shader = LinearGradient(
          colors: const [Color(0xff101f38), Color(0xf012213e), Color(0x0012213e)],
          stops: w < 440 ? const [0, .37, .86] : const [0, .27, .68],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_Valley oldDelegate) => oldDelegate.online != online;
}

class DesktopGlyph extends StatelessWidget {
  const DesktopGlyph(this.icon, {super.key, this.active = false});
  final IconData icon;
  final bool active;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: active ? c.primary : c.primary.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Icon(icon, size: 21, color: active ? c.onPrimary : c.primary),
    );
  }
}
