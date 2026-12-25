import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/spotify_theme.dart';

/// A stable cover for songs without an image. The same track gets the same
/// landscape in the player, library, and queue, even without a connection.
class Soundscape extends StatelessWidget {
  const Soundscape({super.key, required this.accent, this.identity = ''});
  final Color accent;
  final String identity;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _Landscape(
        accent,
        identity.codeUnits.fold<int>(17, (h, c) => (31 * h + c) & 0x7fffffff),
      ),
      size: Size.infinite,
      isComplex: true,
    ),
  );
}

class _Landscape extends CustomPainter {
  const _Landscape(this.accent, this.seed);
  final Color accent;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width;
    final h = size.height;
    final fine = size.shortestSide > 96;
    final random = math.Random(seed);
    final warm = accent == SpotifyColors.happy;
    final pink = accent == SpotifyColors.enjoyment;
    final night = accent == SpotifyColors.lonely;
    final sky = warm
        ? const [Color(0xFF684493), Color(0xFFED707A), Color(0xFFFFCF7B)]
        : pink
        ? const [Color(0xFF571C6B), Color(0xFFF44478), Color(0xFFFF9867)]
        : night
        ? const [Color(0xFF18174A), Color(0xFF785CC4), Color(0xFFFFA19B)]
        : const [Color(0xFF082242), Color(0xFF247998), Color(0xFF88F0D8)];
    final ink = warm || pink
        ? const Color(0xFF220F38)
        : const Color(0xFF090E2C);
    final horizon = h * .68;
    final sun = Offset(
      w * (.41 + random.nextDouble() * .32),
      h * (.32 + random.nextDouble() * .12),
    );
    final r = size.shortestSide * (.119 + random.nextDouble() * .057);
    final sunColor = warm ? const Color(0xFFFFF6AD) : const Color(0xFFFFE6CA);
    final paint = Paint();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(
      Offset.zero & size,
      paint
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: sky,
          stops: const [0, .58, 1],
        ).createShader(Rect.fromLTWH(0, 0, w, horizon)),
    );
    canvas.drawCircle(
      sun,
      r * 2.8,
      paint
        ..shader = RadialGradient(
          colors: [
            sunColor.withValues(alpha: .65),
            sunColor.withValues(alpha: .13),
            sunColor.withValues(alpha: 0),
          ],
          stops: const [0, .48, 1],
        ).createShader(Rect.fromCircle(center: sun, radius: r * 2.8)),
    );
    paint.shader = null;
    if (fine) {
      final stars = math.Random(seed + 1);
      for (int n = 0; n < 85; n++) {
        final p = Offset(stars.nextDouble() * w, stars.nextDouble() * h * .46);
        final radius = stars.nextDouble() * .85;
        paint.color = Colors.white.withValues(alpha: .25 + .62 * radius);
        canvas.drawCircle(p, radius, paint);
        if (n % 15 == 0) {
          canvas.drawOval(
            Rect.fromCenter(center: p, width: .9, height: 6),
            paint,
          );
          canvas.drawOval(
            Rect.fromCenter(center: p, width: 6, height: .9),
            paint,
          );
        }
      }
    }
    canvas.drawCircle(
      sun,
      r,
      paint
        ..color = Colors.white
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white,
            sunColor,
            Color.lerp(sunColor, sky.last, .62)!,
          ],
        ).createShader(Rect.fromCircle(center: sun, radius: r)),
    );
    paint.shader = null;
    // Narrow streaks crossing the light and a flock above the ridge.
    if (fine) {
      final clouds = math.Random(seed + 2);
      for (var n = 0; n < 12; n++) {
        final x = clouds.nextDouble() * w;
        final y = sun.dy + clouds.nextDouble() * r * 1.7;
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(x, y),
            width: w * (.07 + clouds.nextDouble() * .26),
            height: 1 + clouds.nextDouble() * 1.8,
          ),
          paint..color = sunColor.withValues(alpha: .23),
        );
      }
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35
        ..color = ink;
      for (var n = 0; n < 3; n++) {
        final x = sun.dx - r * 1.35 - n * 12;
        final y = sun.dy - r * .16 + (n == 1 ? -10 : n * 4);
        final span = n == 1 ? 7.0 : 4.4;
        canvas.drawPath(
          Path()
            ..moveTo(x - span, y - 2)
            ..quadraticBezierTo(x - 2, y - 2, x, y + 1)
            ..quadraticBezierTo(x + 1, y - 2, x + span, y - 3),
          paint,
        );
      }
      paint.style = PaintingStyle.fill;
    }
    // Layered mountain silhouettes. Use fewer points on list thumbnails.
    for (var layer = 0; layer < 4; layer++) {
      final phase = random.nextDouble() * math.pi * 2;
      final path = Path()..moveTo(0, horizon);
      final steps = fine ? 112 : 26;
      final rough = math.Random(seed + layer);
      for (var i = 0; i <= steps; i++) {
        final u = i / steps;
        final slope = (u - sun.dx / w).abs();
        final y =
            .534 +
            layer * .046 -
            slope * .25 +
            .043 * math.sin(phase + u * 10) +
            .018 * math.cos(phase * 2 + u * 29) +
            rough.nextDouble() * .015;
        path.lineTo(u * w, math.min(y * h, horizon));
      }
      path
        ..lineTo(w, horizon)
        ..close();
      final mist = Color.lerp(sky[1], sky.last, .36)!;
      canvas.drawPath(
        path,
        paint..color = Color.lerp(mist, ink, .24 + layer * .215)!,
      );
    }
    final water = Rect.fromLTRB(0, horizon, w, h);
    canvas.drawRect(
      water,
      paint
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(sky.last, sky[1], .36)!, sky[1], ink],
        ).createShader(water),
    );
    paint.shader = null;
    final ripples = math.Random(seed + 3);
    for (var i = 0; i < (fine ? 125 : 23); i++) {
      final d = ripples.nextDouble();
      final sparkle = i.isEven;
      final x = sparkle
          ? sun.dx + (ripples.nextDouble() - .5) * r * (.55 + 1.6 * d)
          : ripples.nextDouble() * w;
      final y = horizon + d * h * .32;
      paint.color = (sparkle ? sunColor : ink).withValues(
        alpha: (1 - d) * (sparkle ? .78 : .22),
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(x, y),
          width: r * (.07 + ripples.nextDouble() * .65),
          height: .9 + ripples.nextDouble() * 1.3,
        ),
        paint,
      );
    }
    for (final side in [0, 1]) {
      canvas.save();
      if (side == 1) {
        canvas.translate(w, 0);
        canvas.scale(-1, 1);
      }
      final bank = w * (.24 + random.nextDouble() * .16);
      final shore = Path()
        ..moveTo(0, h)
        ..lineTo(0, h * .61)
        ..lineTo(bank * .55, h * .73)
        ..lineTo(bank, h * .81)
        ..lineTo(bank * .46, h * .84)
        ..lineTo(bank * 1.34, h)
        ..close();
      canvas.drawPath(shore, paint..color = ink);
      if (fine) {
        final trees = math.Random(seed + side);
        for (var i = 0; i < 32; i++) {
          final u = trees.nextDouble();
          final x = u * bank * .92;
          final y = h * (.655 + u * .17);
          final length = h * (.12 + trees.nextDouble() * .39) * (1 - u);
          final tree = Path();
          for (var tier = 0; tier < 8; tier++) {
            final top = y - length + tier * length * .106;
            final spread = length * (.028 + tier * .012);
            tree
              ..moveTo(x, top)
              ..lineTo(x - spread, top + length * .27)
              ..lineTo(x + spread, top + length * .27)
              ..close();
          }
          canvas.drawPath(tree, paint);
        }
      }
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Landscape old) =>
      old.accent != accent || old.seed != seed;
}
