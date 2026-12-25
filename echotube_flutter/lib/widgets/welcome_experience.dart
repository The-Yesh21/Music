import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/spotify_theme.dart';
import 'music_ui.dart';
import 'soundscape.dart';

class WelcomeExperience extends StatefulWidget {
  const WelcomeExperience({
    super.key,
    required this.child,
    required this.ready,
    required this.returning,
    required this.failed,
    required this.onRetry,
    this.firstName,
  });

  final Widget child;
  final bool ready;
  final bool returning;
  final bool failed;
  final VoidCallback onRetry;
  final String? firstName;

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
                    color: const Color(0xFF0B0E17),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedBuilder(
                          animation: timeline,
                          child: const Soundscape(
                            accent: SpotifyColors.lonely,
                            identity: 'EchoTube',
                          ),
                          builder: (_, child) => Transform.scale(
                            scale: reduceMotion
                                ? 1
                                : 1 +
                                      .14 *
                                          (1 -
                                              Curves.easeOutCubic.transform(
                                                timeline.value,
                                              )),
                            child: child,
                          ),
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0x220B0E17),
                                Color(0x000B0E17),
                                Color(0xB00B0E17),
                                Color(0xFF0B0E17),
                              ],
                              stops: [0, .38, .68, 1],
                            ),
                          ),
                        ),
                        SafeArea(
                          child: Column(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: const Alignment(0, .70),
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.all(24),
                                    child: AnimatedBuilder(
                                      animation: timeline,
                                      builder: (context, child) {
                                        final t =
                                            reduceMotion ||
                                                _introDone ||
                                                widget.failed
                                            ? 1.0
                                            : const Interval(
                                                .1,
                                                .62,
                                                curve: Curves.easeOutCubic,
                                              ).transform(timeline.value);
                                        return Opacity(
                                          opacity: t,
                                          child: Transform.translate(
                                            offset: Offset(0, 22 * (1 - t)),
                                            child: child,
                                          ),
                                        );
                                      },
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: EchoWordmark(large: true),
                                          ),
                                          const SizedBox(height: 20),
                                          Text(
                                            greeting,
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              fontSize: 19,
                                              color: Colors.white,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          if (widget.failed || _introDone) ...[
                                            const SizedBox(height: 8),
                                            Text(
                                              widget.failed
                                                  ? 'Your library couldn’t open.'
                                                  : 'Opening your local library…',
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                color: Color(0xFFDAE2F4),
                                              ),
                                            ),
                                            const SizedBox(height: 14),
                                            if (widget.failed)
                                              FilledButton(
                                                onPressed: widget.onRetry,
                                                child: const Text('Try again'),
                                              )
                                            else
                                              const SizedBox.square(
                                                dimension: 21,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: SpotifyColors.mint,
                                                    ),
                                              ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                height: 58,
                                child:
                                    !reduceMotion &&
                                        !_introDone &&
                                        !widget.failed
                                    ? TextButton(
                                        onPressed: _skip,
                                        style: TextButton.styleFrom(
                                          foregroundColor: SpotifyColors.mint,
                                        ),
                                        child: const Text('Skip intro'),
                                      )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.expand(key: ValueKey('app-ready')),
          ),
        ),
      ],
    );
  }
}
