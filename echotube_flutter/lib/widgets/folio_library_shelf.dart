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

/// Theme-matched 3D sleeve shelf for browsing every added song.
///
/// Pairs an editorial Spotlight card at the top (showing full artwork, title,
/// artist, metadata pills, and quick actions) with a continuously scrollable
/// 3D perspective sleeve row below. Spine colors adapt to each cover's sampled
/// palette via [ArtworkTint] so the shelf feels rich and cohesive in both light
/// and dark themes.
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
  static const double _introHiddenY = -1.15;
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

  /// Continuous scroll position in sleeve-index units (`0` = newest/front).
  double _scrollOffset = 0.0;
  double _scrollVelocity = 0.0;
  double? _snapTargetOffset;
  bool _isDragging = false;
  double _lastStepX = 64.0;

  Offset? _pointerPos;
  bool _idleWaveActive = false;
  Timer? _idleTimer;

  double get _maxScrollOffset =>
      widget.songs.length <= 1 ? 0.0 : (widget.songs.length - 1).toDouble();

  int get _activeIndex {
    if (widget.songs.isEmpty) return 0;
    return _scrollOffset.round().clamp(0, widget.songs.length - 1);
  }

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
      _snapTargetOffset = null;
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
      _snapTargetOffset = null;
      _resetSpringsForIntro(startTicker: _isTickerEnabled);
    } else if (lengthChanged) {
      _scrollOffset = _scrollOffset.clamp(0.0, _maxScrollOffset);
      if (_snapTargetOffset != null) {
        _snapTargetOffset = _snapTargetOffset!.clamp(0.0, _maxScrollOffset);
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
    _snapTargetOffset = null;
    _idleWaveActive = false;
    _idleTimer?.cancel();
    _pointerPos = details.localPosition;
    _startTickerIfNeeded();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (widget.songs.length <= 1) return;
    final step = math.max(24.0, _lastStepX);
    // Older sleeves trail diagonally to the left, so dragging RIGHT pulls them
    // into the centered spotlight; dragging LEFT returns toward the newest.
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
    if (_scrollVelocity.abs() < 0.08) {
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
      _snapTargetOffset = null;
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
      if (_snapTargetOffset != null) {
        _scrollOffset = _snapTargetOffset!;
        _snapTargetOffset = null;
      }
      _scrollVelocity = 0.0;
      _introSettled = true;
      setState(() {});
      _ticker.stop();
      return;
    }

    var anyMoving = _idleWaveActive || _pointerPos != null || _isDragging;

    // Smooth snap-to-sleeve when the user taps an off-center cover.
    if (!_isDragging && _snapTargetOffset != null) {
      final diff = _snapTargetOffset! - _scrollOffset;
      if (diff.abs() < 0.015) {
        _scrollOffset = _snapTargetOffset!;
        _snapTargetOffset = null;
      } else {
        _scrollOffset += diff * (1.0 - math.exp(-10.0 * dt));
        anyMoving = true;
      }
    } else if (!_isDragging && _scrollVelocity.abs() >= 0.02) {
      // Integrate momentum scroll inertia.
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
    final spread = math.max(size.width, size.height) * 0.14;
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
    final activeIdx = _activeIndex;

    // Animate sleeves currently near the viewport.
    final minAnim = math.max(0, _scrollOffset.floor() - 3);
    final maxAnim = math.min(total - 1, _scrollOffset.ceil() + 10);
    for (var i = minAnim; i <= maxAnim; i++) {
      final spring = _springFor(i, duringIntro: duringIntro);
      final relIntro = (i - minAnim).clamp(0, 10);

      double targetY;
      double targetZ;
      if (duringIntro &&
          introTime <= 0.06 + (10 - relIntro).clamp(0, 10) * 0.02) {
        targetY = _introHiddenY;
        targetZ = 0.0;
        anyMoving = true;
      } else {
        var lift = (i == activeIdx && !_isDragging) ? 0.34 : 0.0;
        final center = _projectedCenters[i];
        if (activeCursor != null && center != null) {
          final dx = center.dx - activeCursor.dx;
          final dy = (center.dy - activeCursor.dy) * 0.55;
          final influence = math.exp(-(dx * dx + dy * dy) / spreadSq);
          final waveLift = (_isDragging ? 0.32 : 0.58) * influence;
          if (waveLift > lift) lift = waveLift;
        }
        targetY = lift;
        targetZ = lift * 0.30;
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
    if (_activeIndex == index && (_scrollOffset - index).abs() < 0.18) {
      widget.onPlaySong(song, widget.songs);
      return;
    }
    _scrollVelocity = 0.0;
    _idleWaveActive = false;
    _idleTimer?.cancel();
    _snapTargetOffset = index.toDouble();
    _startTickerIfNeeded();
  }

  void _scrubToFraction(double fraction) {
    final target = fraction.clamp(0.0, 1.0) * _maxScrollOffset;
    if ((target - _scrollOffset).abs() < 0.001) return;
    _scrollVelocity = 0.0;
    _snapTargetOffset = null;
    _idleWaveActive = false;
    _idleTimer?.cancel();
    setState(() => _scrollOffset = target);
    _startTickerIfNeeded();
  }

  @override
  Widget build(BuildContext context) {
    final songs = widget.songs;
    final total = songs.length;
    final activeIdx = _activeIndex;
    final activeSong = songs.isEmpty ? null : songs[activeIdx];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = SpotifyColors.scaffoldBackground;

    return ColoredBox(
      color: bgColor,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final ultraCompact = bounds.maxHeight < 320;
            final compactHeight = bounds.maxHeight < 460;
            final horizontalPad = bounds.maxWidth <= 760 ? 20.0 : 32.0;

            return Stack(
              children: [
                // Subtle ambient artwork glow behind the Spotlight & shelf.
                if (activeSong != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ArtworkTint(
                        url: activeSong.imageUrl,
                        fallback: moodColor(activeSong.category),
                        builder: (context, tint) => DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                tint.withValues(alpha: isDark ? 0.24 : 0.16),
                                bgColor.withValues(alpha: 0.0),
                                bgColor,
                              ],
                              stops: const [0.0, 0.56, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPad,
                        compactHeight ? 6 : 10,
                        horizontalPad,
                        compactHeight ? 4 : 8,
                      ),
                      child: _ShelfTopBar(
                        songCount: total,
                        onImport: widget.onImportPlaylist,
                        onSwitchToList: widget.onSwitchToList,
                        onShuffle: widget.onShuffle,
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
                      child: Row(
                        children: [
                          for (final label in widget.filters)
                            Padding(
                              padding: const EdgeInsets.only(right: 7),
                              child: ChoiceChip(
                                label: Text(label),
                                selected: label == widget.selectedFilter,
                                showCheckmark: false,
                                visualDensity: compactHeight
                                    ? VisualDensity.compact
                                    : VisualDensity.standard,
                                onSelected: (_) => widget.onSelectFilter(label),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (songs.isEmpty)
                      Expanded(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              'No songs in this view yet',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: SpotifyColors.textSecondary,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      if (!ultraCompact) ...[
                        if (!compactHeight) const SizedBox(height: 10),
                        if (activeSong != null)
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              horizontalPad,
                              compactHeight ? 6 : 4,
                              horizontalPad,
                              compactHeight ? 4 : 8,
                            ),
                            child: _SpotlightCard(
                              song: activeSong,
                              compact:
                                  compactHeight ||
                                  MediaQuery.textScalerOf(context).scale(14) >
                                      19,
                              isCurrent:
                                  widget.currentSongKey == activeSong.songKey,
                              onPlay: () =>
                                  widget.onPlaySong(activeSong, songs),
                              onLike: () => widget.onToggleLike(activeSong),
                              onDownload: () =>
                                  widget.onDownloadSong(activeSong),
                              onRemove: () => widget.onRemoveSong(activeSong),
                            ),
                          ),
                      ],
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, stageBounds) {
                            return Listener(
                              behavior: HitTestBehavior.translucent,
                              onPointerSignal: _handlePointerSignal,
                              onPointerHover: (e) =>
                                  _handlePointerMove(e.localPosition),
                              onPointerCancel: (_) => _handlePointerEnd(),
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onHorizontalDragStart: _handleDragStart,
                                onHorizontalDragUpdate: _handleDragUpdate,
                                onHorizontalDragEnd: _handleDragEnd,
                                child: ClipRect(
                                  child: _buildDiagonalSleeves(
                                    songs: songs,
                                    width: stageBounds.maxWidth,
                                    height: stageBounds.maxHeight,
                                    isDark: isDark,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      if (total > 1)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            horizontalPad + 4,
                            compactHeight ? 2 : 6,
                            horizontalPad + 4,
                            compactHeight ? 6 : 12,
                          ),
                          child: _ShelfScrollRail(
                            progress: _maxScrollOffset == 0
                                ? 0
                                : (_scrollOffset / _maxScrollOffset).clamp(
                                    0.0,
                                    1.0,
                                  ),
                            current: activeIdx + 1,
                            total: total,
                            onScrub: _scrubToFraction,
                          ),
                        ),
                    ],
                  ],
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
    required bool isDark,
  }) {
    if (height < 40 || width < 40) return const SizedBox.shrink();

    final isPhone = width <= 760;
    final heightCap = (height * 0.72) / 1.38;
    final widthCap = isPhone ? width * 0.38 : width * 0.24;
    final sleeveW = math.min(heightCap, widthCap).clamp(64.0, 198.0);
    final sleeveH = sleeveW * 1.36;
    final spineW = (sleeveW * 0.13).clamp(8.0, 20.0);
    final topEdgeH = (sleeveW * 0.052).clamp(4.0, 10.0);

    // Anchor the active sleeve near horizontal center (slightly right so the
    // receding left trail shows depth without clipping the active cover).
    final stepX = sleeveW * (isPhone ? 0.50 : 0.56);
    final stepY = sleeveH * 0.065;
    _lastStepX = stepX;

    final originX = (width - sleeveW - spineW) * (isPhone ? 0.58 : 0.54);
    final baselineY = ((height - sleeveH - topEdgeH) * 0.58).clamp(
      8.0,
      math.max(8.0, height - sleeveH - topEdgeH - 4.0),
    );
    final liftPx = math.min(height * 0.14, sleeveH * 0.20);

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
    final activeIdx = _activeIndex;
    final children = <Widget>[];

    // Render back-to-front so front/newer sleeves overlap rear sleeves cleanly.
    for (var i = maxVisibleIdx; i >= minVisibleIdx; i--) {
      final song = songs[i];
      final spring = _springs[i];
      final yOffset = spring?.y ?? (_introSettled ? 0.0 : _introHiddenY);
      final zOffset = spring?.z ?? 0.0;
      final vy = spring?.vy ?? 0.0;

      final rel = i - _scrollOffset;
      final baseLeft = originX - rel * stepX;
      final baseTop = baselineY - rel * stepY;

      if (baseLeft + sleeveW + spineW < -60 || baseLeft > width + 60) {
        continue;
      }

      // Gently scale down distant sleeves to reinforce 3D perspective depth.
      final depthScale = (1.0 - rel.abs() * 0.045).clamp(0.80, 1.0);
      final liftedTop = baseTop - yOffset * liftPx;
      final scale = (depthScale * (1.0 + zOffset * 0.10)).clamp(0.76, 1.12);
      final tiltX = (-vy * 0.012).clamp(-0.18, 0.18);
      final isActive = i == activeIdx;
      final isCurrent = widget.currentSongKey == song.songKey;

      _projectedCenters[i] = Offset(
        baseLeft + sleeveW * 0.5,
        liftedTop + sleeveH * 0.45,
      );

      children.add(
        Positioned(
          key: ValueKey('folio-sleeve-${song.songKey}'),
          left: baseLeft,
          top: liftedTop,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0014)
              ..rotateY(0.28)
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
                isActive: isActive,
                isCurrent: isCurrent,
                isDark: isDark,
              ),
            ),
          ),
        ),
      );
    }

    return Stack(clipBehavior: Clip.none, children: children);
  }
}

class _SpotlightCard extends StatelessWidget {
  const _SpotlightCard({
    required this.song,
    required this.compact,
    required this.isCurrent,
    required this.onPlay,
    required this.onLike,
    required this.onDownload,
    required this.onRemove,
  });

  final Song song;
  final bool compact;
  final bool isCurrent;
  final VoidCallback onPlay;
  final VoidCallback onLike;
  final VoidCallback onDownload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final artSize = compact ? 58.0 : (screenWidth < 410 ? 74.0 : 88.0);
    final categoryAccent = moodColor(song.category);

    return ArtworkTint(
      url: song.imageUrl,
      fallback: categoryAccent,
      builder: (context, tint) => AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        padding: EdgeInsets.all(compact ? 10 : 12),
        decoration: BoxDecoration(
          color: ambientSurface(
            tint,
            SpotifyColors.surface,
            strength: SpotifyColors.isDark ? 0.16 : 0.10,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isCurrent
                ? SpotifyColors.accent.withValues(alpha: 0.65)
                : SpotifyColors.divider,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: SpotifyColors.isDark ? 0.34 : 0.07,
              ),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          children: [
            GestureDetector(
              onTap: onPlay,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox.square(
                  dimension: artSize,
                  child: AlbumArt(
                    url: song.imageUrl,
                    identity: song.songKey,
                    accent: categoryAccent,
                    decodeWidth: 280,
                  ),
                ),
              ),
            ),
            SizedBox(width: compact ? 10 : 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    song.title,
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: compact ? 16 : 19,
                      fontWeight: FontWeight.w600,
                      height: 1.12,
                      color: SpotifyColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      song.artist,
                      if (compact) song.category,
                      if (compact && song.playCount > 0) '${song.playCount}×',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 12 : 13,
                      color: SpotifyColors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (!compact) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _MetaPill(
                          label: song.category,
                          color: categoryAccent,
                        ),
                        if (song.playCount > 0)
                          _MetaPill(label: '${song.playCount}×'),
                        if (song.isDownloaded) const _MetaPill(label: 'Offline'),
                      ],
                    ),
                  ],
                  SizedBox(height: compact ? 6 : 8),
                  Wrap(
                    spacing: 2,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Material(
                        color: SpotifyColors.accentFill,
                        borderRadius: BorderRadius.circular(18),
                        child: InkWell(
                          onTap: onPlay,
                          borderRadius: BorderRadius.circular(18),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: compact ? 10 : 11,
                              vertical: compact ? 4 : 5,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isCurrent
                                      ? Icons.graphic_eq_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 16,
                                  color: SpotifyColors.onFill,
                                ),
                                if (!compact) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    isCurrent ? 'Playing' : 'Play',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: SpotifyColors.onFill,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      _CompactAction(
                        tooltip: song.isLiked ? 'Unlike' : 'Like',
                        icon: song.isLiked
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: song.isLiked
                            ? SpotifyColors.accent
                            : SpotifyColors.textSecondary,
                        onPressed: onLike,
                      ),
                      _CompactAction(
                        tooltip: song.isDownloaded ? 'Downloaded' : 'Download',
                        icon: song.isDownloaded
                            ? Icons.download_done_rounded
                            : Icons.download_for_offline_outlined,
                        color: song.isDownloaded
                            ? SpotifyColors.accent
                            : SpotifyColors.textSecondary,
                        onPressed: onDownload,
                      ),
                      _CompactAction(
                        tooltip: 'Remove from Library',
                        icon: Icons.delete_outline_rounded,
                        color: const Color(0xFFEF4444).withValues(alpha: 0.85),
                        onPressed: onRemove,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? SpotifyColors.textSecondary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint.withValues(alpha: SpotifyColors.isDark ? 0.18 : 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: color != null
                ? (SpotifyColors.isDark ? color : SpotifyColors.textPrimary)
                : SpotifyColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _CompactAction extends StatelessWidget {
  const _CompactAction({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 32,
      child: IconButton(
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.zero,
          minimumSize: const Size(32, 32),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 19, color: color),
      ),
    );
  }
}

class _FolioSleeve3D extends StatelessWidget {
  const _FolioSleeve3D({
    required this.song,
    required this.width,
    required this.height,
    required this.spineWidth,
    required this.topEdgeHeight,
    required this.isActive,
    required this.isCurrent,
    required this.isDark,
  });

  final Song song;
  final double width;
  final double height;
  final double spineWidth;
  final double topEdgeHeight;
  final bool isActive;
  final bool isCurrent;
  final bool isDark;

  Color _darken(Color c, double factor) => Color.fromARGB(
        255,
        (c.r * 255 * factor).round().clamp(0, 255),
        (c.g * 255 * factor).round().clamp(0, 255),
        (c.b * 255 * factor).round().clamp(0, 255),
      );

  @override
  Widget build(BuildContext context) {
    final fallbackAccent = moodColor(song.category);

    return ArtworkTint(
      url: song.imageUrl,
      fallback: fallbackAccent,
      builder: (context, tint) {
        final spineColor = _darken(tint, isDark ? 0.62 : 0.72);
        return SizedBox(
          width: width + spineWidth,
          height: height + topEdgeHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Cream lined page top edge (#EFE7D6).
              Positioned(
                left: spineWidth * 0.45,
                top: 0,
                width: width,
                height: topEdgeHeight,
                child: const CustomPaint(painter: _PageEdgePainter()),
              ),
              // Left spine colored to match the cover's own palette.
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
                        _darken(spineColor, 0.85),
                        Color.lerp(spineColor, Colors.white, 0.18)!,
                        _darken(spineColor, 0.70),
                      ],
                    ),
                  ),
                ),
              ),
              // Clean uninterrupted hardcover artwork face.
              Positioned(
                left: spineWidth - 1,
                top: topEdgeHeight,
                width: width,
                height: height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(5),
                    ),
                    border: Border.all(
                      color: isCurrent
                          ? SpotifyColors.accent.withValues(alpha: 0.9)
                          : isActive
                              ? (isDark
                                    ? Colors.white.withValues(alpha: 0.75)
                                    : SpotifyColors.textPrimary.withValues(
                                        alpha: 0.35,
                                      ))
                              : (isDark
                                    ? Colors.white.withValues(alpha: 0.14)
                                    : Colors.black.withValues(alpha: 0.10)),
                      width: isActive || isCurrent ? 1.5 : 0.8,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark
                              ? (isActive ? 0.72 : 0.50)
                              : (isActive ? 0.28 : 0.16),
                        ),
                        blurRadius: isActive ? 22 : 12,
                        offset: Offset(-6, isActive ? 12 : 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(4),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AlbumArt(
                          url: song.imageUrl,
                          identity: song.songKey,
                          accent: fallbackAccent,
                          decodeWidth: 360,
                        ),
                        // Subtle clearcoat sheen without obscuring artwork.
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0x28FFF3E4),
                                Color(0x00FFFFFF),
                                Color(0x1E000000),
                              ],
                              stops: [0.0, 0.42, 1.0],
                            ),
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
      },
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
    final compactShuffle =
        MediaQuery.textScalerOf(context).scale(15) > 20 &&
        MediaQuery.sizeOf(context).width < 460;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Your library',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: SpotifyColors.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'List view',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          padding: EdgeInsets.zero,
          onPressed: onSwitchToList,
          icon: Icon(
            Icons.view_list_rounded,
            color: SpotifyColors.textPrimary,
            size: 21,
          ),
        ),
        IconButton(
          tooltip: 'Import YouTube Playlist',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          padding: EdgeInsets.zero,
          onPressed: onImport,
          icon: Icon(
            Icons.playlist_add_rounded,
            color: SpotifyColors.textPrimary,
            size: 21,
          ),
        ),
        const SizedBox(width: 4),
        if (compactShuffle)
          IconButton.filled(
            tooltip: 'Shuffle',
            style: IconButton.styleFrom(
              backgroundColor: SpotifyColors.accentFill,
              foregroundColor: SpotifyColors.onFill,
              minimumSize: const Size(36, 36),
            ),
            onPressed: songCount == 0 ? null : onShuffle,
            icon: const Icon(Icons.shuffle_rounded, size: 18),
          )
        else
          Material(
            color: SpotifyColors.accentFill,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: songCount == 0 ? null : onShuffle,
              borderRadius: BorderRadius.circular(18),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.shuffle_rounded,
                      size: 16,
                      color: SpotifyColors.onFill,
                    ),
                    SizedBox(width: 5),
                    Text(
                      'Shuffle',
                      maxLines: 1,
                      style: TextStyle(
                        color: SpotifyColors.onFill,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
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
                  color: SpotifyColors.textSecondary.withValues(alpha: 0.78),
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
                  // Progress 0 starts at the right (front/newest sleeve).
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
                            height: 2.5,
                            width: trackW,
                            decoration: BoxDecoration(
                              color: SpotifyColors.divider,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          Positioned(
                            left: thumbLeft,
                            child: Container(
                              width: thumbW,
                              height: 4,
                              decoration: BoxDecoration(
                                color: SpotifyColors.accent,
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
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: SpotifyColors.textSecondary,
              ),
            ),
          ],
        );
      },
    );
  }
}
