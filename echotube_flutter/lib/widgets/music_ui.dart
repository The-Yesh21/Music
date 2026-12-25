import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/spotify_theme.dart';

class EchoWordmark extends StatelessWidget {
  const EchoWordmark({super.key, this.large = false});
  final bool large;

  @override
  Widget build(BuildContext context) {
    final size = large ? 38.0 : 17.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final h in const [.45, .94, 1.38, .72, 1.05, .5])
          Container(
            width: size * .17,
            height: size * h,
            margin: EdgeInsets.only(right: size * .105),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: large ? SpotifyColors.mint : SpotifyColors.accent,
            ),
          ),
        SizedBox(width: size * .4),
        Flexible(
          child: Text(
            'EchoTube',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              height: 1.15,
              fontSize: size,
              letterSpacing: -size * .045,
              fontWeight: FontWeight.w800,
              color: large ? Colors.white : SpotifyColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class RoundAction extends StatelessWidget {
  const RoundAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
    tooltip: label,
    onPressed: onTap,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(46),
      foregroundColor: SpotifyColors.textPrimary,
      backgroundColor: SpotifyColors.surface,
    ),
    icon: Icon(icon, size: 23),
  );
}

/// The color and silhouette of a mood are consistent across Home and Search.
class MoodTile extends StatelessWidget {
  const MoodTile({
    super.key,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.compact = false,
  });
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final swatch = moodColor(title);
    const ink = Color(0xFF15152A);
    return Semantics(
      button: true,
      label: subtitle == null ? 'Play $title mix' : null,
      child: Material(
        color: swatch,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(19),
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(painter: _Motif(title, compact)),
              ),
              Padding(
                padding: EdgeInsets.all(compact ? 11 : 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!compact) ...[
                      const Icon(
                        Icons.play_circle_fill_rounded,
                        color: ink,
                        size: 27,
                      ),
                      const Spacer(),
                    ],
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        title,
                        maxLines: 1,
                        style: TextStyle(
                          color: ink,
                          fontSize: compact ? 15 : 23,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.4,
                        ),
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: ink,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Motif extends CustomPainter {
  const _Motif(this.title, this.compact);
  final String title;
  final bool compact;
  @override
  void paint(Canvas canvas, Size size) {
    final unit = math.min(size.height, size.width);
    final radius = unit * (compact ? .32 : .51);
    canvas.save();
    canvas.translate(
      size.width * (compact ? .64 : .85),
      size.height * (compact ? .31 : .35),
    );
    final ink = Paint()..color = const Color(0xFF161628);
    if (title == 'Happy') {
      for (var i = 0; i < 16; i++) {
        canvas.rotate(math.pi / 8);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(-radius * .077, -radius, radius * .154, radius * .45),
            Radius.circular(radius * .08),
          ),
          ink,
        );
      }
      canvas.drawCircle(Offset.zero, radius * .43, ink);
    } else if (title == 'Lonely') {
      final disc = Rect.fromCircle(center: Offset.zero, radius: radius * .87);
      canvas.drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addOval(disc),
          Path()..addOval(disc.shift(Offset(radius * .42, -radius * .39))),
        ),
        ink,
      );
      for (final star in [
        (0.38, -.28, .34),
        (-.84, -.7, .17),
        (.68, .07, .13),
      ]) {
        canvas.save();
        canvas.translate(radius * star.$1, radius * star.$2);
        final r = radius * star.$3;
        canvas.drawPath(
          Path()
            ..moveTo(0, -r)
            ..quadraticBezierTo(0, 0, r, 0)
            ..quadraticBezierTo(0, 0, 0, r)
            ..quadraticBezierTo(0, 0, -r, 0)
            ..quadraticBezierTo(0, 0, 0, -r),
          ink,
        );
        canvas.restore();
      }
    } else {
      for (var i = 0; i < 10; i++) {
        canvas.rotate(math.pi / 5);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(radius * .53, 0),
            width: radius,
            height: radius * .34,
          ),
          ink,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Motif old) =>
      old.title != title || old.compact != compact;
}
