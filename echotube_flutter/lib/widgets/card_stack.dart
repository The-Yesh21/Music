import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../models/song.dart';
import '../theme/spotify_theme.dart';
import 'album_art.dart';

class SongCardStack extends StatefulWidget {
  const SongCardStack({
    super.key,
    required this.songs,
    required this.currentSong,
    required this.isPlaying,
    required this.onPlaySong,
    required this.onTogglePlay,
    required this.onOpenSong,
    this.visibleCount = 4,
  });

  final List<Song> songs;
  final Song? currentSong;
  final bool isPlaying;
  final void Function(Song song, List<Song> queue) onPlaySong;
  final void Function(Song song, List<Song> queue) onOpenSong;
  final VoidCallback onTogglePlay;
  final int visibleCount;

  @override
  State<SongCardStack> createState() => _SongCardStackState();
}

class _SongCardStackState extends State<SongCardStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion =
      AnimationController.unbounded(vsync: this)..addListener(() {
        setState(() => _drag = uiLerp(_from, _to, _motion.value));
      });
  late List<String> _keys = [for (final song in widget.songs) song.songKey];
  double _drag = 0;
  double _from = 0;
  double _to = 0;
  bool _animating = false;

  @override
  void didUpdateWidget(covariant SongCardStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextKeys = widget.songs.map((song) => song.songKey).toSet();
    _keys = [
      ..._keys.where(nextKeys.contains),
      ...nextKeys.difference(_keys.toSet()),
    ];
    final nextSong = widget.currentSong?.songKey;
    if (nextSong != oldWidget.currentSong?.songKey &&
        nextSong != null &&
        _keys.remove(nextSong)) {
      _keys.insert(0, nextSong);
    }
  }

  @override
  void initState() {
    super.initState();
    final active = widget.currentSong?.songKey;
    if (active != null && _keys.remove(active)) _keys.insert(0, active);
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  List<Song> get _queue {
    final songs = {for (final song in widget.songs) song.songKey: song};
    return [for (final key in _keys) ?songs[key]];
  }

  Future<void> _settle({
    required bool advance,
    required double direction,
    required double width,
  }) async {
    // A tap on a control also cancels the surrounding horizontal recognizer.
    if (_animating || (!advance && _drag == 0)) return;
    final departing = _keys.firstOrNull;
    final reduce = MediaQuery.disableAnimationsOf(context);
    _animating = true;
    try {
      if (!reduce) {
        _from = _drag;
        _to = advance ? direction * (width + 45) : 0;
        if (advance) {
          await _motion
              .animateTo(
                1,
                duration: const Duration(milliseconds: 245),
                curve: Curves.easeInCubic,
              )
              .orCancel;
        } else {
          await _motion
              .animateWith(
                SpringSimulation(
                  const SpringDescription(mass: 1, stiffness: 390, damping: 27),
                  0,
                  1,
                  0,
                ),
              )
              .orCancel;
        }
      }
      if (!mounted) return;
      final rotate = advance && _keys.length > 1 && _keys.first == departing;
      setState(() {
        if (rotate) _keys.add(_keys.removeAt(0));
        _drag = 0;
      });
      if (rotate) {
        if (!reduce) HapticFeedback.selectionClick();
        // Browse silently while paused. During playback a committed swipe skips once.
        if (widget.isPlaying) {
          final queue = _queue;
          widget.onPlaySong(queue.first, queue);
        }
      }
    } on TickerCanceled {
      // The screen was removed while a card was moving.
    } finally {
      _animating = false;
      if (mounted) {
        _from = 0;
        _to = 0;
        _motion.value = 0;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final queue = _queue;
    if (queue.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: ListTile(
          tileColor: SpotifyColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          leading: const Icon(Icons.library_music_outlined),
          title: const Text('Your Walk-In Stack is empty'),
          subtitle: const Text('Add a few songs to start a stack.'),
        ),
      );
    }

    final current = queue.first;
    final isCurrent = current.songKey == widget.currentSong?.songKey;
    final playing = isCurrent && widget.isPlaying;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final width = bounds.maxWidth;
        final cardSize = width - 40;
        final cardHeight =
            (cardSize * .70).clamp(212.0, 336.0) +
            (MediaQuery.textScalerOf(context).scale(20) - 20).clamp(0, 30) * 2;
        final count = math.min(widget.visibleCount, queue.length);
        void next() => _settle(advance: count > 1, direction: -1, width: width);
        final progress = (_drag.abs() / (cardSize * .70)).clamp(0.0, 1.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Focus(
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    count > 1 &&
                    (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                        event.logicalKey == LogicalKeyboardKey.arrowRight)) {
                  next();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: SizedBox(
                height: cardHeight + 14,
                width: width,
                child: ClipRect(
                  child: Stack(
                    alignment: Alignment.topCenter,
                    children: [
                      for (var index = count - 1; index > 0; index--)
                        Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..translateByDouble(
                              0,
                              (index - progress) * 5.0,
                              0,
                              1,
                            )
                            ..scaleByDouble(
                              1 - (index - progress) * .055,
                              1,
                              1,
                              1,
                            ),
                          child: SizedBox(
                            key: ValueKey('back:${queue[index].songKey}'),
                            width: cardSize,
                            height: cardHeight,
                            child: _Sleeve(
                              song: queue[index],
                              shade: index * .16,
                            ),
                          ),
                        ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: count > 1
                            ? (details) {
                                if (_animating) return;
                                setState(() {
                                  final delta = details.primaryDelta ?? 0;
                                  _drag += _drag.abs() > cardSize * .44
                                      ? delta * .55
                                      : delta;
                                });
                              }
                            : null,
                        onHorizontalDragCancel: () =>
                            _settle(advance: false, direction: 0, width: width),
                        onHorizontalDragEnd: count > 1
                            ? (details) {
                                final velocity = details.primaryVelocity ?? 0;
                                final advance =
                                    _drag.abs() >= cardSize * .24 ||
                                    (_drag.abs() > 22 && velocity.abs() > 570);
                                _settle(
                                  advance: advance,
                                  direction: _drag < 0 ? -1 : 1,
                                  width: width,
                                );
                              }
                            : null,
                        child: Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..setEntry(3, 2, .0008)
                            ..translateByDouble(_drag, 0, 0, 1)
                            ..rotateZ((_drag / 750).clamp(-.22, .22))
                            ..rotateY((_drag / 1800).clamp(-.12, .12)),
                          child: SizedBox(
                            width: cardSize,
                            height: cardHeight,
                            child: HeroMode(
                              enabled: !reduce,
                              child: Hero(
                                tag: 'walk-in:${current.songKey}',
                                child: _Sleeve(
                                  song: current,
                                  playing: playing,
                                  onNext: count > 1 ? next : null,
                                  position:
                                      widget.songs.indexWhere(
                                        (s) => s.songKey == current.songKey,
                                      ) +
                                      1,
                                  total: queue.length,
                                  onOpen: () =>
                                      widget.onOpenSong(current, queue),
                                  onPlay: isCurrent
                                      ? widget.onTogglePlay
                                      : () => widget.onPlaySong(current, queue),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

double uiLerp(double start, double end, double value) =>
    start + (end - start) * value;

class _Sleeve extends StatelessWidget {
  const _Sleeve({
    required this.song,
    this.shade = 0,
    this.playing = false,
    this.onOpen,
    this.onPlay,
    this.onNext,
    this.position = 1,
    this.total = 1,
  });
  final Song song;
  final double shade;
  final bool playing;
  final VoidCallback? onOpen;
  final VoidCallback? onPlay;
  final VoidCallback? onNext;
  final int position;
  final int total;

  @override
  Widget build(BuildContext context) {
    final active = onOpen != null;
    return Material(
      color: SpotifyColors.surface,
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AlbumArt(
            url: song.imageUrl,
            identity: song.songKey,
            accent: moodColor(song.category),
          ),
          if (!active)
            ColoredBox(color: Colors.black.withValues(alpha: shade))
          else ...[
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x99060B1A),
                    Color(0x00060B1A),
                    Color(0x33060B1A),
                    Color(0xF5060B1A),
                  ],
                  stops: [0, .31, .53, 1],
                ),
              ),
            ),
            Semantics(
              key: ValueKey('open-card:${song.songKey}'),
              button: true,
              label: 'Open ${song.title}',
              child: InkWell(onTap: onOpen),
            ),
            Positioned(
              top: 10,
              left: 18,
              right: 10,
              child: Row(
                children: [
                  const Icon(
                    Icons.layers_rounded,
                    color: SpotifyColors.mint,
                    size: 19,
                  ),
                  const SizedBox(width: 7),
                  const Expanded(
                    child: Text(
                      'Walk-In Stack',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (total > 1) ...[
                    Text(
                      '$position / $total',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Next card',
                      onPressed: onNext,
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0x4D050923),
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              left: 19,
              right: 16,
              bottom: 17,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: IgnorePointer(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 28,
                              height: 1.06,
                              letterSpacing: -.85,
                              fontWeight: FontWeight.w800,
                              shadows: [
                                Shadow(color: Colors.black54, blurRadius: 10),
                              ],
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFE4E7F6),
                              fontSize: 15,
                              height: 1.12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  IconButton.filled(
                    onPressed: onPlay,
                    tooltip: playing
                        ? 'Pause ${song.title}'
                        : 'Play ${song.title}',
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(55),
                      backgroundColor: SpotifyColors.accentFill,
                      foregroundColor: SpotifyColors.onFill,
                    ),
                    icon: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      child: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        key: ValueKey(playing),
                        size: 32,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
