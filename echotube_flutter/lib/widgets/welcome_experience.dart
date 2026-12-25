import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/spotify_theme.dart';
import 'album_art.dart';

class WelcomeExperience extends StatefulWidget {
  const WelcomeExperience({
    super.key,
    required this.child,
    required this.ready,
    required this.returning,
    required this.failed,
    required this.onRetry,
    this.firstName,
    this.artworkUrl,
  });

  final Widget child;
  final bool ready;
  final bool returning;
  final bool failed;
  final VoidCallback onRetry;
  final String? firstName;
  final String? artworkUrl;

  @override
  State<WelcomeExperience> createState() => _WelcomeExperienceState();
}

class _WelcomeExperienceState extends State<WelcomeExperience>
    with SingleTickerProviderStateMixin {
  AnimationController? _timeline;
  Timer? _release;
  bool _introDone = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _timeline =
        AnimationController(
          vsync: this,
          duration: MediaQuery.disableAnimationsOf(context)
              ? const Duration(milliseconds: 240)
              : const Duration(milliseconds: 2240),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed) _finish();
        });
    _timeline!.forward();
  }

  void _skip() {
    _timeline?.stop();
    _finish();
  }

  void _finish() {
    if (!mounted || _introDone) return;
    setState(() => _introDone = true);
    _release = Timer(const Duration(milliseconds: 460), () {
      if (!mounted) return;
      final completed = _timeline;
      setState(() => _timeline = null);
      completed?.dispose();
    });
  }

  @override
  void dispose() {
    _release?.cancel();
    _timeline?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final timeline = _timeline ?? kAlwaysCompleteAnimation;
    final show = !_introDone || !widget.ready;
    final name = widget.firstName?.trim().split(RegExp(r'\s+')).firstOrNull;
    final greeting = widget.returning
        ? (name == null || name.isEmpty
              ? 'Welcome back'
              : 'Welcome back, $name')
        : 'Welcome to EchoTube';

    return Stack(
      fit: StackFit.expand,
      children: [
        if (!show) widget.child,
        IgnorePointer(
          ignoring: !show,
          child: AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 440),
            switchOutCurve: Curves.easeInOutCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, -.025),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: show
                ? Material(
                    key: const ValueKey('welcome'),
                    color: SpotifyColors.scaffoldBackground,
                    child: SafeArea(
                      child: LayoutBuilder(
                        builder: (context, bounds) => AnimatedBuilder(
                          animation: timeline,
                          builder: (context, _) {
                            final t = timeline.value;
                            final compact =
                                _introDone || reduceMotion || widget.failed;
                            final size = math
                                .min(
                                  bounds.maxWidth * .55,
                                  bounds.maxHeight * .37,
                                )
                                .clamp(74.0, 214.0);
                            final reveal = compact
                                ? (widget.failed || _introDone ? 1.0 : t)
                                : const Interval(
                                    .55,
                                    .91,
                                    curve: Curves.easeOutCubic,
                                  ).transform(t);
                            return Stack(
                              fit: StackFit.expand,
                              children: [
                                Center(
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.fromLTRB(
                                      24,
                                      18,
                                      24,
                                      58,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (compact)
                                          Opacity(
                                            opacity: reveal,
                                            child: Image.asset(
                                              'assets/app_icon.png',
                                              cacheWidth: 128,
                                              width: 74,
                                              height: 74,
                                            ),
                                          )
                                        else
                                          RepaintBoundary(
                                            child: SizedBox.square(
                                              dimension: size,
                                              child: Stack(
                                                alignment: Alignment.center,
                                                children: [
                                                  Positioned.fill(
                                                    child: CustomPaint(
                                                      painter: _WelcomeRecord(
                                                        t,
                                                      ),
                                                    ),
                                                  ),
                                                  Opacity(
                                                    opacity: const Interval(
                                                      .28,
                                                      .47,
                                                    ).transform(t),
                                                    child: ClipOval(
                                                      child: Image.asset(
                                                        'assets/app_icon.png',
                                                        cacheWidth: 128,
                                                        width: size * .19,
                                                        height: size * .19,
                                                        fit: BoxFit.cover,
                                                      ),
                                                    ),
                                                  ),
                                                  if (widget.ready &&
                                                      (widget
                                                              .artworkUrl
                                                              ?.isNotEmpty ??
                                                          false))
                                                    _ArtworkHandoff(
                                                      url: widget.artworkUrl!,
                                                      progress: const Interval(
                                                        .87,
                                                        1.0,
                                                        curve: Curves.easeInOut,
                                                      ).transform(t),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        const SizedBox(height: 18),
                                        if (!compact)
                                          SizedBox(
                                            height: 20,
                                            child: CustomPaint(
                                              size: const Size(40, 20),
                                              painter: _WelcomeMeter(t),
                                            ),
                                          ),
                                        Transform.translate(
                                          offset: Offset(0, (1 - reveal) * 10),
                                          child: Opacity(
                                            opacity: reveal,
                                            child: Column(
                                              children: [
                                                Text(
                                                  'EchoTube',
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .headlineMedium
                                                      ?.copyWith(
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                ),
                                                const SizedBox(height: 9),
                                                Text(
                                                  greeting,
                                                  textAlign: TextAlign.center,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .titleMedium,
                                                ),
                                                const SizedBox(height: 5),
                                                Text(
                                                  widget.failed
                                                      ? 'Your library couldn’t open.'
                                                      : _introDone
                                                      ? 'Opening your local library…'
                                                      : _dayLine(
                                                          DateTime.now().hour,
                                                        ),
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: SpotifyColors
                                                        .textSecondary,
                                                  ),
                                                ),
                                                if (widget.failed) ...[
                                                  const SizedBox(height: 12),
                                                  FilledButton(
                                                    onPressed: widget.onRetry,
                                                    child: const Text(
                                                      'Try again',
                                                    ),
                                                  ),
                                                ] else if (_introDone) ...[
                                                  const SizedBox(height: 18),
                                                  const SizedBox.square(
                                                    dimension: 20,
                                                    child:
                                                        CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                        ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (!compact && t >= .16)
                                  Positioned(
                                    bottom: 6,
                                    right: 16,
                                    child: TextButton(
                                      onPressed: _skip,
                                      child: const Text('Skip intro'),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  )
                : const SizedBox.expand(key: ValueKey('app-ready')),
          ),
        ),
      ],
    );
  }
}

class _ArtworkHandoff extends StatelessWidget {
  const _ArtworkHandoff({required this.url, required this.progress});
  final String url;
  final double progress;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: Opacity(
        opacity: progress,
        child: Transform.translate(
          offset: Offset(-8 * progress, -22 * progress),
          child: Transform.scale(
            scale: .86 + .14 * progress,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: AlbumArt(url: url, accent: SpotifyColors.accentFill),
            ),
          ),
        ),
      ),
    );
  }
}

String _dayLine(int hour) => switch (hour) {
  >= 5 && < 12 => 'Start your day with a little rhythm.',
  >= 12 && < 17 => 'Find your afternoon soundtrack.',
  >= 17 && < 22 => 'Set the mood for your evening.',
  _ => 'Just you and your music.',
};

class _WelcomeRecord extends CustomPainter {
  const _WelcomeRecord(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width * .47;
    final formation = const Interval(
      .11,
      .42,
      curve: Curves.easeOutCubic,
    ).transform(t);
    final ripple = const Interval(0, .35, curve: Curves.easeOut).transform(t);
    final glow = Paint()
      ..shader = RadialGradient(
        colors: [
          SpotifyColors.accentFill.withValues(alpha: .22 * ripple),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius * 1.55));
    canvas.drawCircle(center, radius * 1.55, glow);
    final paint = Paint()
      ..color = SpotifyColors.accentFill.withValues(alpha: (1 - ripple) * .8);
    canvas.drawCircle(
      center,
      3 + ripple * radius * .58,
      paint..style = PaintingStyle.stroke,
    );
    if (formation == 0) return;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(.43 + formation * .57);
    final spin = const Interval(.32, 1, curve: Curves.easeOut).transform(t);
    canvas.rotate(spin * math.pi * 2.35);
    paint.style = PaintingStyle.fill;
    canvas.drawShadow(
      Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: radius)),
      Colors.black.withValues(alpha: .50),
      10,
      true,
    );
    paint.color = const Color(0xFF171416).withValues(alpha: formation);
    canvas.drawCircle(Offset.zero, radius, paint);
    paint.style = PaintingStyle.stroke;
    paint.strokeWidth = 1;
    for (var i = 0; i < 26; i++) {
      final r = radius * (.29 + i * .026);
      paint.color = Colors.white.withValues(
        alpha: formation * (i % 5 == 0 ? .23 : .085),
      );
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: r),
        i * .18,
        2 * math.pi * formation,
        false,
        paint,
      );
    }
    paint.style = PaintingStyle.fill;
    paint.shader = SweepGradient(
      colors: [
        Colors.transparent,
        Colors.white.withValues(alpha: .17 * formation),
        Colors.transparent,
        Colors.transparent,
        Colors.white.withValues(alpha: .1 * formation),
        Colors.transparent,
      ],
      stops: const [0, .12, .22, .55, .70, 1],
    ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius));
    canvas.drawCircle(Offset.zero, radius, paint);
    paint.shader = null;
    paint.color = SpotifyColors.accentFill.withValues(alpha: formation);
    canvas.drawCircle(Offset.zero, radius * .285, paint);
    canvas.restore();
    canvas.drawCircle(center, 2, Paint()..color = const Color(0xFF24201E));
  }

  @override
  bool shouldRepaint(_WelcomeRecord oldDelegate) => oldDelegate.t != t;
}

class _WelcomeMeter extends CustomPainter {
  const _WelcomeMeter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final reveal = const Interval(.36, .62).transform(t);
    final paint = Paint()
      ..color = SpotifyColors.orangeAccent.withValues(alpha: reveal)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 5; i++) {
      final x = size.width * (i + 1) / 6;
      final height = (3 + 5 * (.5 + .5 * math.sin(t * 36 + i * 1.4))) * reveal;
      canvas.drawLine(
        Offset(x, size.height / 2 - height),
        Offset(x, size.height / 2 + height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WelcomeMeter oldDelegate) => oldDelegate.t != t;
}
