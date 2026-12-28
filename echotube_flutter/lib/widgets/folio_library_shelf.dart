import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../models/song.dart';
import '../theme/spotify_theme.dart';
import 'album_art.dart';

class _SleeveSpring {
  _SleeveSpring({required double initialY}) : y = initialY;

  double y;
  double vy = 0.0;
  double z = 0.0;
  double vz = 0.0;
}

/// Pure-black 3D rising-row shelf for browsing every added song.
///
/// Sleeves render with perspective depth (`rotateY(0.32)`), a darkened spine
/// strip, a cream lined top edge (`#EFE7D6`), and real song artwork. The entire
/// diagonal row scrolls continuously with momentum inertia so libraries of any
/// size can be browsed smoothly at 60/120fps.
class FolioLibraryShelf extends StatefulWidget {
  const FolioLibraryShelf({
    super.key,
    required this.songs,
    required this.filters,
    required this.selectedFilter,
    required this.onSelectFilter,
    required this.onPlaySong,
    required this.onToggleLike,
    required this.onDownloadSong,
    required this.onRemoveSong,
    required this.onShuffle,
    required this.onImportPlaylist,
    required this.onSwitchToList,
    this.currentSongKey,
  });

  final List<Song> songs;
  final List<String> filters;
  final String selectedFilter;
  final ValueChanged<String> onSelectFilter;
  final void Function(Song song, List<Song> queue) onPlaySong;
  final ValueChanged<Song> onToggleLike;
  final ValueChanged<Song> onDownloadSong;
  final ValueChanged<Song> onRemoveSong;
  final VoidCallback onShuffle;
  final VoidCallback onImportPlaylist;
  final VoidCallback onSwitchToList;
  final String? currentSongKey;

  @override
  State<FolioLibraryShelf> createState() => _FolioLibraryShelfState();
}

class _FolioLibraryShelfState extends State<FolioLibraryShelf>
    with SingleTickerProviderStateMixin {
  static const double _springK = 70.0;
  static const double _springC = 12.5;
  static const int _subSteps = 4;
  static const double _maxDt = 0.05;
  static const double _introHiddenY = -1.8;
  static const double _flingDecay = 5.0;

  late final Ticker _ticker;
  final Map<int, _SleeveSpring> _springs = <int, _SleeveSpring>{};
  final Map<int, Offset> _projectedCenters = <int, Offset>{};

  Duration _lastTick = Duration.zero;
  bool _hasLastTick = false;
  double _elapsedSec = 0.0;
  double _introOriginSec = 0.0;
  bool _introSettled = false;
  bool _isTickerEnabled = true;
  bool _hasInitializedTickerMode = false;

  /// Continuous scroll position in sleeve-index units (`0` = front/newest).
  double _scrollOffset = 0.0;
  double _scrollVelocity = 0.0;
  bool _isDragging = false;
  double _lastStepX = 60.0;

  Offset? _pointerPos;
  bool _idleWaveActive = false;
  Timer? _idleTimer;
  int? _focusedIndex;

  double get _maxScrollOffset =>
      widget.songs.length <= 1 ? 0.0 : (widget.songs.length - 1).toDouble();

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _resetSpringsForIntro(startTicker: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (!_hasInitializedTickerMode) {
      _hasInitializedTickerMode = true;
      _isTickerEnabled = enabled;
      if (enabled) {
        _resetSpringsForIntro();
      }
      return;
    }
    if (enabled == _isTickerEnabled) return;
    _isTickerEnabled = enabled;
    if (!enabled) {
      _idleTimer?.cancel();
      _idleWaveActive = false;
      _pointerPos = null;
      _scrollVelocity = 0.0;
      if (_ticker.isActive) {
        _ticker.stop();
      }
    } else {
      _resetSpringsForIntro();
    }
  }

  @override
  void didUpdateWidget(covariant FolioLibraryShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    final filterChanged = oldWidget.selectedFilter != widget.selectedFilter;
    final lengthChanged = oldWidget.songs.length != widget.songs.length;
    if (filterChanged) {
      _scrollOffset = 0.0;
      _scrollVelocity = 0.0;
      _focusedIndex = null;
      _resetSpringsForIntro(startTicker: _isTickerEnabled);
    } else if (lengthChanged) {
      _scrollOffset = _scrollOffset.clamp(0.0, _maxScrollOffset);
      if (_focusedIndex != null && _focusedIndex! >= widget.songs.length) {
        _focusedIndex = null;
      }
      _springs.removeWhere((index, _) => index >= widget.songs.length);
      if (_isTickerEnabled) {
        _startTickerIfNeeded();
      }
    }
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  void _resetSpringsForIntro({bool startTicker = true}) {
    _idleTimer?.cancel();
    _idleWaveActive = false;
    _introSettled = false;
    _springs.clear();
    _introOriginSec = _elapsedSec;
    _hasLastTick = false;
    _lastTick = Duration.zero;
    if (startTicker && widget.songs.isNotEmpty) {
      _startTickerIfNeeded();
    }
  }

  _SleeveSpring _springFor(int index, {required bool duringIntro}) {
    return _springs.putIfAbsent(
      index,
      () => _SleeveSpring(initialY: duringIntro ? _introHiddenY : 0.0),
    );
  }

  void _startTickerIfNeeded() {
    if (!mounted || !_isTickerEnabled) return;
    if (!_ticker.isActive) {
      _hasLastTick = false;
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  void _scheduleIdleWave() {
    _idleTimer?.cancel();
    if (!_isTickerEnabled || widget.songs.length < 3 || _isDragging) return;
    _idleTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || !_isTickerEnabled || _isDragging) return;
      final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reduce || _pointerPos != null || widget.songs.length < 3) return;
      _idleWaveActive = true;
      _startTickerIfNeeded();
    });
  }

  void _handlePointerMove(Offset localPos) {
    _idleWaveActive = false;
    _pointerPos = localPos;
    _idleTimer?.cancel();
    _startTickerIfNeeded();
  }

  void _handlePointerEnd() {
    _pointerPos = null;
    if (_introSettled && !_isDragging) {
      _scheduleIdleWave();
    }
    _startTickerIfNeeded();
  }

  void _handleDragStart(DragStartDetails details) {
    _isDragging = true;
    _scrollVelocity = 0.0;
    _idleWaveActive = false;
    _idleTimer?.cancel();
    _pointerPos = details.localPosition;
    _startTickerIfNeeded();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (widget.songs.length <= 1) return;
    final step = math.max(24.0, _lastStepX);
    // Row runs from bottom-right (index 0) off to the left (higher indices),
    // so dragging RIGHT pulls older/left sleeves onto the screen.
    final nextOffset = (_scrollOffset + details.delta.dx / step)
        .clamp(0.0, _maxScrollOffset);
    _pointerPos = details.localPosition;
    if (nextOffset != _scrollOffset) {
      setState(() => _scrollOffset = nextOffset);
    }
    _startTickerIfNeeded();
  }

  void _handleDragEnd(DragEndDetails details) {
    _isDragging = false;
    _pointerPos = null;
    final step = math.max(24.0, _lastStepX);
    final rawVel = details.velocity.pixelsPerSecond.dx / step;
    _scrollVelocity = rawVel.clamp(-18.0, 18.0);
    if (_scrollVelocity.abs() < 0.05) {
      _scrollVelocity = 0.0;
    }
    _startTickerIfNeeded();
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || widget.songs.length <= 1) return;
    final step = math.max(24.0, _lastStepX);
    final delta = event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs()
        ? event.scrollDelta.dx
        : event.scrollDelta.dy;
    final nextOffset =
        (_scrollOffset + delta / (step * 1.4)).clamp(0.0, _maxScrollOffset);
    if (nextOffset != _scrollOffset) {
      _scrollVelocity = 0.0;
      _idleWaveActive = false;
      _idleTimer?.cancel();
      setState(() => _scrollOffset = nextOffset);
      _startTickerIfNeeded();
    }
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    if (!_hasLastTick) {
      _hasLastTick = true;
      _lastTick = elapsed;
      return;
    }
    final rawDt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final dt = rawDt.clamp(0.0, _maxDt);
    if (dt <= 0) return;
    _elapsedSec += dt;

    final total = widget.songs.length;
    if (total == 0) {
      _ticker.stop();
      return;
    }

    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      for (final s in _springs.values) {
        s
          ..y = 0.0
          ..vy = 0.0
          ..z = 0.0
          ..vz = 0.0;
      }
      _scrollVelocity = 0.0;
      _introSettled = true;
      setState(() {});
      _ticker.stop();
      return;
    }

    var anyMoving = _idleWaveActive || _pointerPos != null || _isDragging;

    // Integrate momentum scroll inertia.
    if (!_isDragging && _scrollVelocity.abs() >= 0.02) {
      final nextOffset = (_scrollOffset + _scrollVelocity * dt)
          .clamp(0.0, _maxScrollOffset);
      if (nextOffset == _scrollOffset) {
        _scrollVelocity = 0.0;
      } else {
        _scrollOffset = nextOffset;
        _scrollVelocity *= math.exp(-_flingDecay * dt);
        if (_scrollVelocity.abs() < 0.02) {
          _scrollVelocity = 0.0;
        } else {
          anyMoving = true;
        }
      }
    }

    final size = context.size ?? const Size(390, 720);
    final spread = math.max(size.width, size.height) * 0.135;
    final spreadSq = math.max(1.0, spread * spread);

    final activeKeys = _projectedCenters.keys.toList()..sort();
    Offset? activeCursor = _pointerPos;
    if (activeCursor == null && _idleWaveActive && activeKeys.length >= 3) {
      final pA = _projectedCenters[activeKeys.last];
      final pB = _projectedCenters[activeKeys.first];
      if (pA != null && pB != null) {
        final u = (math.sin(_elapsedSec * 0.45) + 1.0) * 0.5;
        activeCursor = Offset.lerp(pA, pB, u);
      }
    }

    final h = dt / _subSteps;
    final introTime = _elapsedSec - _introOriginSec;
    final duringIntro = !_introSettled;

    // Animate sleeves currently near the viewport.
    final minAnim = math.max(0, _scrollOffset.floor() - 2);
    final maxAnim = math.min(total - 1, _scrollOffset.ceil() + 14);
    for (var i = minAnim; i <= maxAnim; i++) {
      final spring = _springFor(i, duringIntro: duringIntro);
      final isFocused = _focusedIndex == i;
      final relIntro = (i - minAnim).clamp(0, 14);

      double targetY;
      double targetZ;
      if (duringIntro && introTime <= 0.08 + (12 - relIntro).clamp(0, 12) * 0.022) {
        targetY = _introHiddenY;
        targetZ = 0.0;
        anyMoving = true;
      } else {
        var lift = isFocused ? 0.72 : 0.0;
        final center = _projectedCenters[i];
        if (activeCursor != null && center != null) {
          final dx = center.dx - activeCursor.dx;
          final dy = (center.dy - activeCursor.dy) * 0.55;
          final influence = math.exp(-(dx * dx + dy * dy) / spreadSq);
          final waveLift = (_isDragging ? 0.42 : 0.68) * influence;
          if (waveLift > lift) lift = waveLift;
        }
        targetY = lift;
        targetZ = lift * 0.32;
      }

      for (var step = 0; step < _subSteps; step++) {
        final ay = (targetY - spring.y) * _springK - spring.vy * _springC;
        spring.vy += ay * h;
        spring.y += spring.vy * h;

        final az = (targetZ - spring.z) * _springK - spring.vz * _springC;
        spring.vz += az * h;
        spring.z += spring.vz * h;
      }

      if ((spring.y - targetY).abs() > 0.002 ||
          spring.vy.abs() > 0.002 ||
          (spring.z - targetZ).abs() > 0.002 ||
          spring.vz.abs() > 0.002) {
        anyMoving = true;
      }
    }

    // Prune distant spring states so huge libraries keep constant memory.
    if (_springs.length > 64) {
      _springs.removeWhere(
        (idx, _) => idx < minAnim - 12 || idx > maxAnim + 12,
      );
    }

    setState(() {});
    if (!anyMoving) {
      _ticker.stop();
      if (!_introSettled) {
        _introSettled = true;
      }
      if (_pointerPos == null && !_idleWaveActive && !_isDragging) {
        _scheduleIdleWave();
      }
    }
  }

  void _handleSleeveTap(int index) {
    if (index < 0 || index >= widget.songs.length) return;
    final song = widget.songs[index];
    if (_focusedIndex == index) {
      widget.onPlaySong(song, widget.songs);
      return;
    }
    setState(() => _focusedIndex = index);
    _startTickerIfNeeded();
  }

  void _scrubToFraction(double fraction) {
    final target = (fraction.clamp(0.0, 1.0) * _maxScrollOffset);
    if ((target - _scrollOffset).abs() < 0.001) return;
    _scrollVelocity = 0.0;
    _idleWaveActive = false;
    _idleTimer?.cancel();
    setState(() => _scrollOffset = target);
    _startTickerIfNeeded();
  }

  @override
  Widget build(BuildContext context) {
    final songs = widget.songs;
    final focusedSong =
        (_focusedIndex != null &&
                _focusedIndex! >= 0 &&
                _focusedIndex! < songs.length)
            ? songs[_focusedIndex!]
            : null;
    final total = songs.length;

    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final width = bounds.maxWidth;
            final height = bounds.maxHeight;
            final isPhone = width <= 760;

            return Stack(
              children: [
                // Scrollable 3D diagonal sleeve stage (interactive across full canvas).
                if (songs.isEmpty)
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: Center(
                        child: Text(
                          'No songs in this view yet',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFFB3B3B3)),
                        ),
                      ),
                    ),
                  )
                else
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerSignal: _handlePointerSignal,
                      onPointerHover: (e) => _handlePointerMove(e.localPosition),
                      onPointerCancel: (_) => _handlePointerEnd(),
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragStart: _handleDragStart,
                        onHorizontalDragUpdate: _handleDragUpdate,
                        onHorizontalDragEnd: _handleDragEnd,
                        child: _buildDiagonalSleeves(
                          songs: songs,
                          width: width,
                          height: height,
                          isPhone: isPhone,
                        ),
                      ),
                    ),
                  ),

                // Compact top bar + filter row cleanly stacked with zero overlap.
                Positioned(
                  left: isPhone ? 16 : 32,
                  right: isPhone ? 16 : 32,
                  top: 8,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ShelfTopBar(
                        songCount: total,
                        onImport: widget.onImportPlaylist,
                        onSwitchToList: widget.onSwitchToList,
                        onShuffle: widget.onShuffle,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: isPhone ? 14 : 22,
                        runSpacing: 6,
                        children: [
                          for (final label in widget.filters)
                            _ShelfFilterLink(
                              label: label,
                              selected: label == widget.selectedFilter,
                              onTap: () => widget.onSelectFilter(label),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Minimal scroll rail when library has more than one song.
                if (total > 1 && focusedSong == null)
                  Positioned(
                    left: isPhone ? 24 : 64,
                    right: isPhone ? 24 : 64,
                    bottom: 14,
                    child: _ShelfScrollRail(
                      progress: _maxScrollOffset == 0
                          ? 0
                          : (_scrollOffset / _maxScrollOffset).clamp(0.0, 1.0),
                      current: (_scrollOffset.round() + 1).clamp(1, total),
                      total: total,
                      onScrub: _scrubToFraction,
                    ),
                  ),

                // Floating caption & quick actions for the raised sleeve.
                if (focusedSong != null)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: _FocusedSleeveCard(
                      song: focusedSong,
                      isPlayingCurrent:
                          widget.currentSongKey == focusedSong.songKey,
                      onPlay: () => widget.onPlaySong(focusedSong, songs),
                      onLike: () => widget.onToggleLike(focusedSong),
                      onDownload: () => widget.onDownloadSong(focusedSong),
                      onRemove: () {
                        setState(() => _focusedIndex = null);
                        widget.onRemoveSong(focusedSong);
                      },
                      onClose: () {
                        setState(() => _focusedIndex = null);
                        _startTickerIfNeeded();
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildDiagonalSleeves({
    required List<Song> songs,
    required double width,
    required double height,
    required bool isPhone,
  }) {
    final sleeveW = isPhone
        ? (width * 0.36).clamp(112.0, 168.0)
        : (math.min(width, height) * 0.25).clamp(138.0, 206.0);
    final sleeveH = sleeveW * 1.48;
    final spineW = (sleeveW * 0.14).clamp(12.0, 22.0);
    final topEdgeH = (sleeveW * 0.055).clamp(6.0, 11.0);

    // Front sleeve (index == _scrollOffset) anchors near bottom-right;
    // higher indices trail diagonally up-left and scroll smoothly into view.
    final stepX = isPhone ? sleeveW * 0.44 : sleeveW * 0.50;
    final stepY = isPhone ? sleeveH * 0.065 : sleeveH * 0.085;
    _lastStepX = stepX;

    final originX = width - sleeveW * 1.08;
    // Keep the front sleeve bottom cleanly above the bottom scroll rail.
    final bottomClearance = isPhone ? 52.0 : 48.0;
    final originY = math.max(
      110.0,
      height - sleeveH - topEdgeH - bottomClearance,
    );
    final liftPx = sleeveH * 0.34;

    final minVisibleIdx = math.max(
      0,
      (_scrollOffset - (width - originX + sleeveW + spineW) / stepX).floor() -
          1,
    );
    final maxVisibleIdx = math.min(
      songs.length - 1,
      (_scrollOffset + (originX + sleeveW + spineW) / stepX).ceil() + 1,
    );

    _projectedCenters.clear();

    final children = <Widget>[];
    // Render back-to-front so lower indices overlap higher indices cleanly.
    for (var i = maxVisibleIdx; i >= minVisibleIdx; i--) {
      final song = songs[i];
      final spring = _springs[i];
      final yOffset = spring?.y ?? (_introSettled ? 0.0 : _introHiddenY);
      final zOffset = spring?.z ?? 0.0;
      final vy = spring?.vy ?? 0.0;

      final rel = i - _scrollOffset;
      final baseLeft = originX - rel * stepX;
      final baseTop = originY - rel * stepY;

      if (baseLeft + sleeveW + spineW < -80 || baseLeft > width + 80) {
        continue;
      }

      final liftedTop = baseTop - yOffset * liftPx;
      final scale = (1.0 + zOffset * 0.14).clamp(0.88, 1.18);
      final tiltX = (-vy * 0.012).clamp(-0.22, 0.22);
      final isFocused = _focusedIndex == i;
      final isCurrent = widget.currentSongKey == song.songKey;

      _projectedCenters[i] =
          Offset(baseLeft + sleeveW * 0.5, liftedTop + sleeveH * 0.45);

      children.add(
        Positioned(
          key: ValueKey('folio-sleeve-${song.songKey}'),
          left: baseLeft,
          top: liftedTop,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0014)
              ..rotateY(0.32)
              ..rotateX(tiltX)
              ..scaleByDouble(scale, scale, 1.0, 1.0),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _handleSleeveTap(i),
              child: _FolioSleeve3D(
                song: song,
                width: sleeveW,
                height: sleeveH,
                spineWidth: spineW,
                topEdgeHeight: topEdgeH,
                isFocused: isFocused,
                isCurrent: isCurrent,
              ),
            ),
          ),
        ),
      );
    }

    return Stack(clipBehavior: Clip.none, children: children);
  }
}

class _FolioSleeve3D extends StatelessWidget {
  const _FolioSleeve3D({
    required this.song,
    required this.width,
    required this.height,
    required this.spineWidth,
    required this.topEdgeHeight,
    required this.isFocused,
    required this.isCurrent,
  });

  final Song song;
  final double width;
  final double height;
  final double spineWidth;
  final double topEdgeHeight;
  final bool isFocused;
  final bool isCurrent;

  Color _darken(Color c, double factor) => Color.fromARGB(
        255,
        (c.r * 255 * factor).round().clamp(0, 255),
        (c.g * 255 * factor).round().clamp(0, 255),
        (c.b * 255 * factor).round().clamp(0, 255),
      );

  @override
  Widget build(BuildContext context) {
    final baseAccent = moodColor(song.category);
    final spineColor = _darken(baseAccent, 0.62);

    return SizedBox(
      width: width + spineWidth,
      height: height + topEdgeHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Top cream page edge (#efe7d6 with subtle dark rules).
          Positioned(
            left: spineWidth * 0.45,
            top: 0,
            width: width,
            height: topEdgeHeight,
            child: const CustomPaint(painter: _PageEdgePainter()),
          ),
          // Left darkened spine with subtle clearcoat sheen.
          Positioned(
            left: 0,
            top: topEdgeHeight,
            width: spineWidth,
            height: height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: spineColor,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(3),
                ),
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    spineColor,
                    Color.lerp(spineColor, Colors.white, 0.14)!,
                    _darken(spineColor, 0.72),
                  ],
                ),
              ),
            ),
          ),
          // Front hardcover artwork face.
          Positioned(
            left: spineWidth - 1,
            top: topEdgeHeight,
            width: width,
            height: height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(4),
                ),
                border: Border.all(
                  color: isFocused
                      ? Colors.white.withValues(alpha: 0.9)
                      : isCurrent
                          ? SpotifyColors.mint.withValues(alpha: 0.85)
                          : Colors.white.withValues(alpha: 0.14),
                  width: isFocused ? 1.5 : 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isFocused ? 0.78 : 0.58),
                    blurRadius: isFocused ? 24 : 14,
                    offset: const Offset(-6, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(3),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AlbumArt(
                      url: song.imageUrl,
                      identity: song.songKey,
                      accent: baseAccent,
                      decodeWidth: 360,
                    ),
                    // Subtle clearcoat specular reflection + bottom title scrim.
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0x28FFF3E4),
                            Color(0x00FFFFFF),
                            Color(0x28000000),
                            Color(0xC8000000),
                          ],
                          stops: [0.0, 0.34, 0.65, 1.0],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            song.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'serif',
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              height: 1.12,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.74),
                              fontSize: 9.5,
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
          ),
        ],
      ),
    );
  }
}

class _PageEdgePainter extends CustomPainter {
  const _PageEdgePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = const Color(0xFFEFE7D6);
    canvas.drawRect(Offset.zero & size, bg);
    final line = Paint()..strokeWidth = 0.8;
    for (var y = 1.0; y < size.height; y += 2.0) {
      final alpha = 0.06 + ((y.toInt() * 7) % 11) / 100.0;
      line.color = const Color(0xFF5C4328).withValues(alpha: alpha);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _ShelfFilterLink extends StatelessWidget {
  const _ShelfFilterLink({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected
                ? Colors.white
                : Colors.white.withValues(alpha: 0.68),
            decoration:
                selected ? TextDecoration.underline : TextDecoration.none,
            decorationColor: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _ShelfTopBar extends StatelessWidget {
  const _ShelfTopBar({
    required this.songCount,
    required this.onImport,
    required this.onSwitchToList,
    required this.onShuffle,
  });

  final int songCount;
  final VoidCallback onImport;
  final VoidCallback onSwitchToList;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    final subtitle = '$songCount ${songCount == 1 ? 'song' : 'songs'}';

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Your library',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 22,
                  color: Colors.white,
                  height: 1.05,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.68),
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'List view',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          padding: EdgeInsets.zero,
          onPressed: onSwitchToList,
          icon: const Icon(
            Icons.view_list_rounded,
            color: Colors.white,
            size: 20,
          ),
        ),
        IconButton(
          tooltip: 'Import YouTube Playlist',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          padding: EdgeInsets.zero,
          onPressed: onImport,
          icon: const Icon(
            Icons.playlist_add_rounded,
            color: Colors.white,
            size: 20,
          ),
        ),
        const SizedBox(width: 4),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            onTap: songCount == 0 ? null : onShuffle,
            borderRadius: BorderRadius.circular(6),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                'Shuffle',
                maxLines: 1,
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ShelfScrollRail extends StatelessWidget {
  const _ShelfScrollRail({
    required this.progress,
    required this.current,
    required this.total,
    required this.onScrub,
  });

  final double progress;
  final int current;
  final int total;
  final ValueChanged<double> onScrub;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, outer) {
        final showHint =
            outer.maxWidth >= 340 &&
            MediaQuery.textScalerOf(context).scale(11) <= 14;
        return Row(
          children: [
            if (showHint) ...[
              Text(
                'Swipe to browse',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  color: Colors.white.withValues(alpha: 0.45),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final trackW = math.max(1.0, constraints.maxWidth);
                  final thumbW = (trackW * 0.22).clamp(24.0, 64.0).toDouble();
                  final maxLeft = math.max(0.0, trackW - thumbW);
                  // Map right-to-left intuitively: progress 0 starts at the right.
                  final thumbLeft = maxLeft * (1.0 - progress);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) {
                      final frac =
                          1.0 - (d.localPosition.dx / trackW).clamp(0.0, 1.0);
                      onScrub(frac);
                    },
                    onHorizontalDragUpdate: (d) {
                      final frac =
                          1.0 - (d.localPosition.dx / trackW).clamp(0.0, 1.0);
                      onScrub(frac);
                    },
                    child: SizedBox(
                      height: 22,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Container(
                            height: 2,
                            width: trackW,
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                          Positioned(
                            left: thumbLeft,
                            child: Container(
                              width: thumbW,
                              height: 3.5,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '$current / $total',
              maxLines: 1,
              style: TextStyle(
                fontSize: 10.5,
                color: Colors.white.withValues(alpha: 0.60),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FocusedSleeveCard extends StatelessWidget {
  const _FocusedSleeveCard({
    required this.song,
    required this.isPlayingCurrent,
    required this.onPlay,
    required this.onLike,
    required this.onDownload,
    required this.onRemove,
    required this.onClose,
  });

  final Song song;
  final bool isPlayingCurrent;
  final VoidCallback onPlay;
  final VoidCallback onLike;
  final VoidCallback onDownload;
  final VoidCallback onRemove;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xE6141414),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: onPlay,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'serif',
                        fontSize: 15.5,
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      [
                        song.artist,
                        song.category,
                        if (song.playCount > 0) '${song.playCount}×',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: song.isLiked ? 'Unlike' : 'Like',
              onPressed: onLike,
              icon: Icon(
                song.isLiked ? Icons.favorite : Icons.favorite_border,
                color: song.isLiked ? SpotifyColors.mint : Colors.white70,
                size: 19,
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: song.isDownloaded ? 'Downloaded' : 'Download',
              onPressed: onDownload,
              icon: Icon(
                song.isDownloaded
                    ? Icons.download_done_rounded
                    : Icons.download_for_offline_outlined,
                color: song.isDownloaded ? SpotifyColors.mint : Colors.white70,
                size: 19,
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Remove from Library',
              onPressed: onRemove,
              icon: const Icon(
                Icons.delete_outline_rounded,
                color: Color(0xFFF87171),
                size: 19,
              ),
            ),
            Material(
              color: Colors.white,
              shape: const CircleBorder(),
              child: InkWell(
                onTap: onPlay,
                customBorder: const CircleBorder(),
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: Icon(
                    isPlayingCurrent
                        ? Icons.graphic_eq_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.black,
                    size: 18,
                  ),
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Dismiss',
              onPressed: onClose,
              icon: const Icon(
                Icons.close_rounded,
                color: Colors.white54,
                size: 18,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
