import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/spotify_theme.dart';
import 'soundscape.dart';

/// Callback type for splash progress updates
typedef SplashProgressCallback = void Function(double progress, String message);

/// Splash loader with staged progress for cold starts.
/// Shows real initialization progress instead of fixed animation.
class SplashLoader extends StatefulWidget {
  const SplashLoader({
    super.key,
    required this.onProgress,
    required this.child,
    this.initialProgress = 0.0,
    this.initialMessage = 'Initializing…',
  });

  final SplashProgressCallback onProgress;
  final Widget child;
  final double initialProgress;
  final String initialMessage;

  @override
  State<SplashLoader> createState() => _SplashLoaderState();
}

class _SplashLoaderState extends State<SplashLoader>
    with SingleTickerProviderStateMixin {
  late AnimationController _animationController;
  double _progress = 0.0;
  String _message = 'Initializing…';
  bool _completed = false;

  // Loading stages with their weights (should sum to 1.0)
  static const List<_LoadingStage> _stages = [
    _LoadingStage('Flutter binding', 0.05),
    _LoadingStage('Audio session', 0.15),
    _LoadingStage('Database', 0.25),
    _LoadingStage('Asset seeding', 0.15),
    _LoadingStage('Loading library', 0.15),
    _LoadingStage('Building taste', 0.15),
    _LoadingStage('Cloud sync', 0.10),
  ];

  int _currentStage = 0;
  double _stageStartProgress = 0.0;
  Timer? _stageTimer;

  @override
  void initState() {
    super.initState();
    _progress = widget.initialProgress.clamp(0.0, 1.0);
    _message = widget.initialMessage;
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _animationController.forward();

    // Start listening to progress callback
    widget.onProgress(_handleProgress);

    // Auto-advance stages as fallback if progress callbacks are slow
    _startStageTimer();
  }

  void _startStageTimer() {
    _stageTimer?.cancel();
    _stageTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && !_completed && _currentStage < _stages.length - 1) {
        _advanceStage();
      }
    });
  }

  void _advanceStage() {
    if (_currentStage >= _stages.length - 1) return;

    _currentStage++;
    _stageStartProgress = _stages
        .take(_currentStage)
        .fold(0.0, (sum, s) => sum + s.weight);

    final nextProgress = _stages
        .take(_currentStage + 1)
        .fold(0.0, (sum, s) => sum + s.weight);

    setState(() {
      _progress = nextProgress.clamp(0.0, 1.0);
      _message = _stages[_currentStage].label;
    });

    _animationController
      ..reset()
      ..forward();

    _startStageTimer();
  }

  void _handleProgress(double progress, String message) {
    if (!mounted || _completed) return;

    setState(() {
      _progress = progress.clamp(0.0, 1.0);
      _message = message;
    });

    // If we received real progress, sync stages
    if (progress >= 0.95) {
      _complete();
    }
  }

  void _complete() {
    if (!mounted || _completed) return;
    _completed = true;
    _stageTimer?.cancel();

    setState(() {
      _progress = 1.0;
      _message = 'Ready!';
    });

    // Brief pause at 100% before fading out
    Future.delayed(const Duration(milliseconds: 300), () {
      if (mounted) {
        _animationController.reverse().then((_) {
          if (mounted) setState(() => _completed = true);
        });
      }
    });
  }

  @override
  void dispose() {
    _stageTimer?.cancel();
    _animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Stack(
      fit: StackFit.expand,
      children: [
        // Main app content (initially hidden)
        if (_completed)
          AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 400),
            switchInCurve: Curves.easeOutCubic,
            child: widget.child,
          )
        else
          const SizedBox.expand(),

        // Splash overlay
        if (!_completed)
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _animationController,
              builder: (context, _) => Material(
                color: const Color(0xFF0B0E17),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Soundscape background
                    AnimatedBuilder(
                      animation: _animationController,
                      child: const Soundscape(
                        accent: SpotifyColors.lonely,
                        identity: 'EchoTube',
                      ),
                      builder: (context, child) => Transform.scale(
                        scale: reduceMotion
                            ? 1
                            : 1 +
                                0.14 *
                                    (1 -
                                        Curves.easeOutCubic.transform(
                                          _animationController.value,
                                        )),
                        child: child,
                      ),
                    ),

                    // Gradient overlay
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
                          stops: [0, 0.38, 0.68, 1],
                        ),
                      ),
                    ),

                    // Progress content
                    SafeArea(
                      child: Column(
                        children: [
                          const Spacer(),
                          Align(
                            alignment: const Alignment(0, 0.65),
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Logo with animated scale
                                  AnimatedBuilder(
                                    animation: _animationController,
                                    builder: (context, child) => Opacity(
                                      opacity: _animationController.value,
                                      child: Transform.translate(
                                        offset: Offset(
                                          0,
                                          30 * (1 - _animationController.value),
                                        ),
                                        child: child,
                                      ),
                                    ),
                                    child: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: EchoWordmark(large: true),
                                    ),
                                  ),

                                  const SizedBox(height: 24),

                                  // Progress bar
                                  AnimatedBuilder(
                                    animation: _animationController,
                                    builder: (context, child) => Opacity(
                                      opacity: _animationController.value,
                                      child: Transform.translate(
                                        offset: Offset(
                                          0,
                                          20 * (1 - _animationController.value),
                                        ),
                                        child: child,
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        // Progress bar
                                        SizedBox(
                                          width: 200,
                                          child: Column(
                                            children: [
                                              LinearProgressIndicator(
                                                value: _progress,
                                                minHeight: 4,
                                                backgroundColor:
                                                    Colors.white.withValues(
                                                        alpha: 0.1),
                                                valueColor:
                                                    AlwaysStoppedAnimation<
                                                        Color>(
                                                SpotifyColors.mint,
                                              ),
                                                borderRadius:
                                                    BorderRadius.circular(2),
                                              ),
                                              const SizedBox(height: 10),
                                              // Status message
                                              Text(
                                                _message,
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                  color:
                                                      Color(0xFFDAE2F4),
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Spacer(flex: 2),

                          // Skip button (only during animation, not during real progress)
                          if (!_completed &&
                              reduceMotion == false &&
                              _animationController.value < 0.9)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 40),
                              child: TextButton(
                                onPressed: _complete,
                                style: TextButton.styleFrom(
                                  foregroundColor: SpotifyColors.mint,
                                ),
                                child: const Text('Skip'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Internal class for loading stage definitions
class _LoadingStage {
  const _LoadingStage(this.label, this.weight);
  final String label;
  final double weight;
}

/// Wrapper to provide progress callback to AppController
class SplashLoaderProvider extends InheritedWidget {
  const SplashLoaderProvider({
    super.key,
    required this.onProgress,
    required super.child,
  });

  final SplashProgressCallback onProgress;

  static SplashProgressCallback? of(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<SplashLoaderProvider>()
        ?.onProgress;
  }

  @override
  bool updateShouldNotify(SplashLoaderProvider oldWidget) =>
      onProgress != oldWidget.onProgress;
}