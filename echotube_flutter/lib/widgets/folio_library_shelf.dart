import 'dart:async';
import 'dart:math' as math;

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

/// Folio-inspired pure-black 3D rising-row shelf for browsing added songs.
///
/// Each sleeve renders with perspective depth (`rotateY(0.32)`), a darkened
/// spine strip, a cream lined top edge (`#EFE7D6`), and real song artwork.
/// Springs (`K = 70`, `C = 12.5`) are sub-stepped 4x per frame so motion stays
/// smooth at any refresh rate.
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
    this.wordmark = 'Folio',
    this.maxVisibleSleeves = 32,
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
  final String wordmark;
  final int maxVisibleSleeves;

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

  late final Ticker _ticker;
  final List<_SleeveSpring> _springs = <_SleeveSpring>[];
  final Map<int, Offset> _projectedCenters = <int, Offset>{};

  Duration _lastTick = Duration.zero;
  bool _hasLastTick = false;
  double _elapsedSec = 0.0;
  double _introOriginSec = 0.0;
  bool _introSettled = false;
  bool _isTickerEnabled = true;
  bool _hasInitializedTickerMode = false;
  int _windowStart = 0;

  Offset? _pointerPos;
  bool _idleWaveActive = false;
  Timer? _idleTimer;
  int? _focusedGlobalIndex;

  List<Song> get _visibleSongs {
    final total = widget.songs.length;
    if (total == 0) return const [];
    final maxStart = total - 1;
    final safeStart = _windowStart < 0
        ? 0
        : (_windowStart > maxStart ? maxStart : _windowStart);
    final count = math.min(widget.maxVisibleSleeves, total - safeStart);
    return widget.songs.sublist(safeStart, safeStart + count);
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
      if (_ticker.isActive) {
        _ticker.stop();
      }
    } else {
      // Play the rising intro fresh whenever the Library tab becomes visible.
      _resetSpringsForIntro();
    }
  }

  @override
  void didUpdateWidget(covariant FolioLibraryShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    final filterChanged = oldWidget.selectedFilter != widget.selectedFilter;
    final lengthChanged = oldWidget.songs.length != widget.songs.length;
    if (filterChanged) {
      _windowStart = 0;
      _focusedGlobalIndex = null;
      _resetSpringsForIntro(startTicker: _isTickerEnabled);
    } else if (lengthChanged) {
      if (_windowStart >= widget.songs.length) {
        _windowStart = 0;
      }
      _syncSpringCount();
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
    final count = _visibleSongs.length;
    for (var i = 0; i < count; i++) {
      _springs.add(_SleeveSpring(initialY: _introHiddenY));
    }
    _introOriginSec = _elapsedSec;
    _hasLastTick = false;
    _lastTick = Duration.zero;
    if (startTicker && count > 0) {
      _startTickerIfNeeded();
    }
  }

  void _syncSpringCount() {
    final target = _visibleSongs.length;
    while (_springs.length < target) {
      _springs.add(_SleeveSpring(initialY: 0.0));
    }
    if (_springs.length > target) {
      _springs.removeRange(target, _springs.length);
    }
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
    if (!_isTickerEnabled || _visibleSongs.length < 3) return;
    _idleTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || !_isTickerEnabled) return;
      final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reduce || _pointerPos != null || _visibleSongs.length < 3) return;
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
    if (_introSettled) {
      _scheduleIdleWave();
    }
    _startTickerIfNeeded();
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

    final visible = _visibleSongs;
    final count = visible.length;
    if (count == 0) {
      _ticker.stop();
      return;
    }
    _syncSpringCount();

    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      for (final s in _springs) {
        s
          ..y = 0.0
          ..vy = 0.0
          ..z = 0.0
          ..vz = 0.0;
      }
      setState(() {});
      _ticker.stop();
      return;
    }

    final size = context.size ?? const Size(390, 720);
    final spread = math.max(size.width, size.height) * 0.135;
    final spreadSq = math.max(1.0, spread * spread);

    // Determine active pointer (touch/hover or slow idle sweep).
    Offset? activeCursor = _pointerPos;
    if (activeCursor == null && _idleWaveActive && count >= 3) {
      final startIdx = math.min(count - 1, math.max(0, count - 3));
      final endIdx = math.min(count - 1, 1);
      final pA = _projectedCenters[startIdx];
      final pB = _projectedCenters[endIdx];
      if (pA != null && pB != null) {
        final u = (math.sin(_elapsedSec * 0.45) + 1.0) * 0.5;
        activeCursor = Offset.lerp(pA, pB, u);
      }
    }

    final h = dt / _subSteps;
    final introTime = _elapsedSec - _introOriginSec;
    var anyMoving = _idleWaveActive || _pointerPos != null;

    for (var i = 0; i < count; i++) {
      final spring = _springs[i];
      final globalIdx = _windowStart + i;
      final isFocused = _focusedGlobalIndex == globalIdx;

      double targetY;
      double targetZ;
      if (introTime <= 0.10 + (count - i) * 0.022) {
        targetY = _introHiddenY;
        targetZ = 0.0;
        anyMoving = true;
      } else {
        var lift = isFocused ? 0.85 : 0.0;
        final center = _projectedCenters[i];
        if (activeCursor != null && center != null) {
          final dx = center.dx - activeCursor.dx;
          final dy = (center.dy - activeCursor.dy) * 0.55;
          final influence = math.exp(-(dx * dx + dy * dy) / spreadSq);
          final waveLift = 0.78 * influence;
          if (waveLift > lift) lift = waveLift;
        }
        targetY = lift;
        targetZ = lift * 0.35;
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

    setState(() {});
    if (!anyMoving) {
      _ticker.stop();
      if (!_introSettled) {
        _introSettled = true;
      }
      if (_pointerPos == null && !_idleWaveActive) {
        _scheduleIdleWave();
      }
    }
  }

  void _shiftWindow(int delta) {
    final total = widget.songs.length;
    if (total <= widget.maxVisibleSleeves) return;
    final maxStart = total - widget.maxVisibleSleeves;
    final next = (_windowStart + delta).clamp(0, maxStart);
    if (next == _windowStart) return;
    setState(() {
      _windowStart = next;
      _focusedGlobalIndex = null;
    });
    _startTickerIfNeeded();
  }

  void _handleSleeveTap(int localIndex) {
    final visible = _visibleSongs;
    if (localIndex < 0 || localIndex >= visible.length) return;
    final globalIndex = _windowStart + localIndex;
    final song = visible[localIndex];
    if (_focusedGlobalIndex == globalIndex) {
      widget.onPlaySong(song, widget.songs);
      return;
    }
    setState(() {
      _focusedGlobalIndex = globalIndex;
    });
    _startTickerIfNeeded();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleSongs;
    final focusedSong =
        (_focusedGlobalIndex != null &&
                _focusedGlobalIndex! >= 0 &&
                _focusedGlobalIndex! < widget.songs.length)
            ? widget.songs[_focusedGlobalIndex!]
            : null;
    final total = widget.songs.length;
    final canPageBack = _windowStart > 0;
    final canPageForward = _windowStart + visible.length < total;

    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final width = bounds.maxWidth;
            final height = bounds.maxHeight;
            final isPhone = width <= 760;
            final wordmarkSize = isPhone
                ? math.min(height * 0.24, width * 0.28)
                : math.min(height * 0.42, width * 0.28);

            return Stack(
              children: [
                // Layer 1: Giant thin high-contrast serif wordmark (behind sleeves).
                Positioned(
                  left: 0,
                  right: 0,
                  top: isPhone ? height * 0.14 : height * 0.12,
                  child: IgnorePointer(
                    child: Center(
                      child: Text(
                        widget.wordmark,
                        maxLines: 1,
                        overflow: TextOverflow.visible,
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontWeight: FontWeight.w300,
                          fontSize: wordmarkSize,
                          height: 0.95,
                          letterSpacing: -wordmarkSize * 0.03,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),

                // Layer 2: Interactive filter link row right beneath the wordmark.
                Positioned(
                  left: isPhone ? 16 : 36,
                  right: isPhone ? 16 : 36,
                  top: isPhone
                      ? height * 0.14 + wordmarkSize * 0.98
                      : height * 0.12 + wordmarkSize * 0.96,
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: isPhone ? 14 : 24,
                    runSpacing: 6,
                    children: [
                      for (final label in widget.filters)
                        _FolioFilterLink(
                          label: label,
                          selected: label == widget.selectedFilter,
                          onTap: () => widget.onSelectFilter(label),
                        ),
                    ],
                  ),
                ),

                // Layer 3: Rising 3D diagonal sleeve row (passes IN FRONT of wordmark).
                if (visible.isEmpty)
                  Positioned(
                    left: 24,
                    right: 24,
                    top: isPhone ? height * 0.58 : height * 0.64,
                    child: const IgnorePointer(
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
                      onPointerDown: (e) => _handlePointerMove(e.localPosition),
                      onPointerMove: (e) => _handlePointerMove(e.localPosition),
                      onPointerHover: (e) => _handlePointerMove(e.localPosition),
                      onPointerUp: (_) => _handlePointerEnd(),
                      onPointerCancel: (_) => _handlePointerEnd(),
                      child: _buildDiagonalSleeves(
                        visible: visible,
                        width: width,
                        height: height,
                        isPhone: isPhone,
                      ),
                    ),
                  ),

                // Layer 4: Top Folio nav bar (always on top).
                Positioned(
                  left: isPhone ? 16 : 32,
                  right: isPhone ? 16 : 32,
                  top: 8,
                  child: _FolioTopBar(
                    songCount: total,
                    canPageBack: canPageBack,
                    canPageForward: canPageForward,
                    windowLabel: total > visible.length
                        ? '${_windowStart + 1}–${_windowStart + visible.length} / $total'
                        : null,
                    onPageBack: () => _shiftWindow(-12),
                    onPageForward: () => _shiftWindow(12),
                    onImport: widget.onImportPlaylist,
                    onSwitchToList: widget.onSwitchToList,
                    onShuffle: widget.onShuffle,
                  ),
                ),

                // Layer 5: Floating caption & quick actions for the raised sleeve.
                if (focusedSong != null)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 18,
                    child: _FocusedSleeveCard(
                      song: focusedSong,
                      isPlayingCurrent:
                          widget.currentSongKey == focusedSong.songKey,
                      onPlay: () => widget.onPlaySong(focusedSong, widget.songs),
                      onLike: () => widget.onToggleLike(focusedSong),
                      onDownload: () => widget.onDownloadSong(focusedSong),
                      onRemove: () {
                        setState(() => _focusedGlobalIndex = null);
                        widget.onRemoveSong(focusedSong);
                      },
                      onClose: () {
                        setState(() => _focusedGlobalIndex = null);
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
    required List<Song> visible,
    required double width,
    required double height,
    required bool isPhone,
  }) {
    final sleeveW = isPhone
        ? (width * 0.34).clamp(108.0, 156.0)
        : (math.min(width, height) * 0.24).clamp(132.0, 198.0);
    final sleeveH = sleeveW * 1.48;
    final spineW = (sleeveW * 0.14).clamp(12.0, 22.0);
    final topEdgeH = (sleeveW * 0.055).clamp(6.0, 11.0);

    // Front sleeve (i = 0) sits near bottom-right; row runs diagonally up-left.
    final stepX = isPhone ? sleeveW * 0.42 : sleeveW * 0.50;
    final stepY = isPhone ? sleeveH * 0.085 : sleeveH * 0.11;
    final originX = width - sleeveW * 1.06;
    final originY = height - sleeveH * (isPhone ? 0.96 : 0.92);
    final liftPx = sleeveH * 0.46;

    _projectedCenters.clear();

    final children = <Widget>[];
    // Render back-to-front so front sleeves (i = 0) overlap rear sleeves cleanly.
    for (var i = visible.length - 1; i >= 0; i--) {
      final song = visible[i];
      final spring = i < _springs.length ? _springs[i] : _SleeveSpring(initialY: 0);
      final baseLeft = originX - i * stepX;
      final baseTop = originY - i * stepY;
      // Skip painting completely off-screen left sleeves for crisp 60/120fps.
      if (baseLeft + sleeveW + spineW < -60) continue;

      final liftedTop = baseTop - spring.y * liftPx;
      final scale = (1.0 + spring.z * 0.14).clamp(0.88, 1.18);
      final tiltX = (-spring.vy * 0.012).clamp(-0.22, 0.22);
      final isFocused = _focusedGlobalIndex == (_windowStart + i);
      final isCurrent = widget.currentSongKey == song.songKey;

      _projectedCenters[i] = Offset(baseLeft + sleeveW * 0.5, liftedTop + sleeveH * 0.45);

      children.add(
        Positioned(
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

class _FolioFilterLink extends StatelessWidget {
  const _FolioFilterLink({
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
        padding: const EdgeInsets.symmetric(vertical: 2),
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

class _FolioTopBar extends StatelessWidget {
  const _FolioTopBar({
    required this.songCount,
    required this.canPageBack,
    required this.canPageForward,
    required this.windowLabel,
    required this.onPageBack,
    required this.onPageForward,
    required this.onImport,
    required this.onSwitchToList,
    required this.onShuffle,
  });

  final int songCount;
  final bool canPageBack;
  final bool canPageForward;
  final String? windowLabel;
  final VoidCallback onPageBack;
  final VoidCallback onPageForward;
  final VoidCallback onImport;
  final VoidCallback onSwitchToList;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // Signature Folio mark (#b8a58a tile with dark vertical spine bar).
        Container(
          width: 28,
          height: 32,
          decoration: BoxDecoration(
            color: const Color(0xFFB8A58A),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Align(
            alignment: const Alignment(-0.22, 0),
            child: Container(
              width: 7,
              height: 20,
              decoration: BoxDecoration(
                color: const Color(0xFF16120D),
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'EchoTube',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 18,
                  color: Colors.white,
                  height: 1.0,
                ),
              ),
              Text(
                windowLabel ??
                    '$songCount ${songCount == 1 ? 'song' : 'songs'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  color: Colors.white.withValues(alpha: 0.70),
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        if (canPageBack || canPageForward) ...[
          IconButton(
            tooltip: 'Newer shelf',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: canPageBack ? onPageBack : null,
            icon: const Icon(
              Icons.chevron_left_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: 'Older shelf',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: canPageForward ? onPageForward : null,
            icon: const Icon(
              Icons.chevron_right_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
        ],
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
