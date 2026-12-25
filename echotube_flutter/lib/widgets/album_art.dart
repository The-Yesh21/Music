import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

class AlbumArt extends StatelessWidget {
  const AlbumArt({
    super.key,
    this.url,
    required this.accent,
    this.decodeWidth = 640,
  });

  final String? url;
  final Color accent;
  final int decodeWidth;

  @override
  Widget build(BuildContext context) {
    final address = url?.trim();
    final fallback = CustomPaint(painter: _SleevePainter(accent));
    if (address == null || address.isEmpty) return fallback;
    return CachedNetworkImage(
      imageUrl: address,
      fit: BoxFit.cover,
      memCacheWidth: decodeWidth,
      fadeInDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      placeholder: (_, _) => fallback,
      errorWidget: (_, _, _) => fallback,
    );
  }
}

class _SleevePainter extends CustomPainter {
  const _SleevePainter(this.accent);
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final edge = Color.lerp(const Color(0xFF252020), accent, .37)!;
    final ink = Color.lerp(const Color(0xFF151215), accent, .15)!;
    canvas.drawRect(rect, Paint()..color = edge);
    final center = Offset(size.width * .69, size.height * .44);
    final radius = size.shortestSide * .46;
    final paint = Paint()..color = ink;
    canvas.drawCircle(center, radius, paint);
    paint.style = PaintingStyle.stroke;
    paint.strokeWidth = math.max(.65, size.shortestSide / 300);
    for (var ring = 0; ring < 16; ring++) {
      paint.color = Colors.white.withValues(alpha: ring % 4 == 0 ? .16 : .065);
      final r = radius * (.31 + ring * .043);
      canvas.drawCircle(center, r, paint);
    }
    paint.style = PaintingStyle.fill;
    paint.color = Color.lerp(accent, const Color(0xFFE8D4B4), .30)!;
    canvas.drawCircle(center, radius * .25, paint);
    paint.color = ink;
    canvas.drawCircle(center, math.max(1, radius * .034), paint);
    if (size.width > 100) {
      paint.color = Colors.white.withValues(alpha: .28);
      final line = size.width * .15;
      for (var n = 0; n < 3; n++) {
        final start = Offset(size.width * .075, size.height * (.32 + n * .038));
        canvas.drawLine(start, start + Offset(line * (1 - n * .18), 0), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SleevePainter oldDelegate) =>
      oldDelegate.accent != accent;
}

/// Samples a downscaled copy of an album image. Only color values are cached.
class ArtworkTint extends StatefulWidget {
  const ArtworkTint({
    super.key,
    required this.url,
    required this.fallback,
    required this.builder,
  });

  final String? url;
  final Color fallback;
  final Widget Function(BuildContext, Color) builder;

  @override
  State<ArtworkTint> createState() => _ArtworkTintState();
}

class _ArtworkTintState extends State<ArtworkTint> {
  static final _colors = <String, Color>{};
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Color? _color;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant ArtworkTint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _resolve();
  }

  void _detach() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _resolve() {
    _detach();
    final generation = ++_generation;
    final url = widget.url?.trim();
    _color = _colors[url];
    if (url == null || url.isEmpty || _color != null) return;
    final provider = ResizeImage(
      CachedNetworkImageProvider(url),
      width: 28,
      height: 28,
    );
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) {
      _detach();
      unawaited(_sample(info, url, generation));
    }, onError: (Object _, StackTrace? _) => _detach());
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  Future<void> _sample(ImageInfo info, String url, int generation) async {
    ui.Color? color;
    try {
      final bytes = await info.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (bytes == null) return;
      final scores = <int, double>{};
      int? best;
      for (var i = 0; i + 3 < bytes.lengthInBytes; i += 4) {
        if (bytes.getUint8(i + 3) < 230) continue;
        final r = bytes.getUint8(i) ~/ 32;
        final g = bytes.getUint8(i + 1) ~/ 32;
        final b = bytes.getUint8(i + 2) ~/ 32;
        final max = math.max(r, math.max(g, b));
        final min = math.min(r, math.min(g, b));
        if (max < 2 || min > 5 || max - min < 2) continue;
        final key = r * 64 + g * 8 + b;
        scores.update(
          key,
          (value) => value + max - min,
          ifAbsent: () => (max - min).toDouble(),
        );
        if (best == null || scores[key]! > scores[best]!) best = key;
      }
      if (best != null) {
        color = Color.fromARGB(
          255,
          (best ~/ 64) * 32 + 16,
          (best ~/ 8 % 8) * 32 + 16,
          (best % 8) * 32 + 16,
        );
      }
    } finally {
      info.dispose();
    }
    if (color == null || !mounted || generation != _generation) return;
    if (_colors.length >= 64) _colors.remove(_colors.keys.first);
    _colors[url] = color;
    setState(() => _color = color);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _color ?? widget.fallback);
}

Color ambientSurface(Color artwork, Color surface, {double strength = .12}) =>
    Color.alphaBlend(artwork.withValues(alpha: strength), surface);

String playbackArtworkTag(String songKey) => 'echotube-art:$songKey';
