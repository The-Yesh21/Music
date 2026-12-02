import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/spotify_theme.dart';

class PeacefulMusicCard extends StatelessWidget {
  const PeacefulMusicCard({
    super.key,
    required this.animate,
    required this.onTap,
  });

  final bool animate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = SpotifyColors.isDark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context) || !animate;
    final accent = dark ? const Color(0xFFFFC091) : const Color(0xFF853B1B);
    return Material(
      color: dark ? const Color(0xFF39251E) : const Color(0xFFF4DCC1),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          child: Row(
            children: [
              RepaintBoundary(
                child: TweenAnimationBuilder<double>(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 1800),
                  tween: Tween(begin: 0, end: 1),
                  curve: Curves.easeOutCubic,
                  builder: (context, progress, _) => CustomPaint(
                    size: const Size.square(62),
                    painter: _RecordSleevePainter(reduceMotion ? 1 : progress),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Peaceful Music',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Essential Classics on YouTube',
                      style: TextStyle(color: accent),
                    ),
                  ],
                ),
              ),
              Icon(Icons.arrow_forward_rounded, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecordSleevePainter extends CustomPainter {
  const _RecordSleevePainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    canvas.scale(side / 62);
    final paint = Paint()..color = const Color(0xFFC1663B);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(1, 2, 49, 58),
        const Radius.circular(5),
      ),
      paint,
    );
    canvas.translate(31 + 4 * progress, 31);
    canvas.rotate(progress * math.pi * 1.1);
    const disc = Rect.fromLTWH(-26, -26, 52, 52);
    paint.shader = const SweepGradient(
      colors: [
        Color(0xFF221C1A),
        Color(0xFF685347),
        Color(0xFF191719),
        Color(0xFF383330),
        Color(0xFF64564F),
        Color(0xFF221C1A),
      ],
    ).createShader(disc);
    canvas.drawCircle(Offset.zero, 26, paint);
    paint
      ..shader = null
      ..color = const Color(0x3AFAE2C7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65;
    for (final radius in [14.0, 17.0, 20.0, 23.0]) {
      canvas.drawCircle(Offset.zero, radius, paint);
    }
    paint
      ..style = PaintingStyle.fill
      ..color = const Color(0xFFEDB983);
    canvas.drawCircle(Offset.zero, 9, paint);
    paint.color = const Color(0xFFB95F39);
    canvas.drawArc(
      const Rect.fromLTWH(-9, -9, 18, 18),
      math.pi / 6,
      math.pi,
      true,
      paint,
    );
    paint.color = const Color(0xFF241D19);
    canvas.drawCircle(Offset.zero, 1.5, paint);
  }

  @override
  bool shouldRepaint(_RecordSleevePainter oldDelegate) =>
      oldDelegate.progress != progress;
}
