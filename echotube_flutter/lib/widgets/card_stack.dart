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
    if (_animating) return;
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
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 360);
    return LayoutBuilder(
      builder: (context, bounds) {
        final width = bounds.maxWidth;
        final cardSize = math.min(width * .70, 374.0);
        final count = math.min(widget.visibleCount, queue.length);
        void next() => _settle(advance: count > 1, direction: -1, width: width);
        final progress = (_drag.abs() / (cardSize * .70)).clamp(0.0, 1.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Walk-In Stack',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${queue.length} ${queue.length == 1 ? 'track' : 'tracks'}${queue.length > 1 ? ' · Swipe to discover' : ''}',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: SpotifyColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  IconButton(
                    tooltip: 'Next card',
                    onPressed: count > 1 ? next : null,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      backgroundColor: SpotifyColors.surface,
                      foregroundColor: SpotifyColors.textPrimary,
                      side: BorderSide(color: SpotifyColors.divider),
                    ),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 21),
                  ),
                ],
              ),
            ),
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
              child: ArtworkTint(
                url: current.imageUrl,
                fallback: moodColor(current.category),
                builder: (context, tint) => AnimatedContainer(
                  duration: duration,
                  width: width,
                  height: cardSize + 40,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(.15, .10),
                      radius: .60,
                      colors: [
                        tint.withValues(
                          alpha: SpotifyColors.isDark ? .25 : .22,
                        ),
                        tint.withValues(alpha: .065),
                        tint.withValues(alpha: 0),
                      ],
                    ),
                  ),
                  child: ClipRect(
                    child: Stack(
                      alignment: const Alignment(-.18, .03),
                      children: [
                        for (var index = count - 1; index > 0; index--)
                          Transform(
                            alignment: Alignment.center,
                            transform: Matrix4.identity()
                              ..translateByDouble(
                                index * 13.0 - progress * 8,
                                index * 5.0,
                                0,
                                1,
                              )
                              ..rotateZ((index - progress * .62) * .078)
                              ..scaleByDouble(
                                1 - index * .036 + progress * .022,
                                1 - index * .036 + progress * .022,
                                1,
                                1,
                              ),
                            child: SizedBox.square(
                              key: ValueKey('back:${queue[index].songKey}'),
                              dimension: cardSize,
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
                          onHorizontalDragCancel: () => _settle(
                            advance: false,
                            direction: 0,
                            width: width,
                          ),
                          onHorizontalDragEnd: count > 1
                              ? (details) {
                                  final velocity = details.primaryVelocity ?? 0;
                                  final advance =
                                      _drag.abs() >= cardSize * .24 ||
                                      (_drag.abs() > 22 &&
                                          velocity.abs() > 570);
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
                            child: SizedBox.square(
                              dimension: cardSize,
                              child: HeroMode(
                                enabled: !reduce,
                                child: Hero(
                                  tag: 'walk-in:${current.songKey}',
                                  child: _Sleeve(
                                    song: current,
                                    playing: playing,
                                    onOpen: () =>
                                        widget.onOpenSong(current, queue),
                                    onPlay: isCurrent
                                        ? widget.onTogglePlay
                                        : () =>
                                              widget.onPlaySong(current, queue),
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
  });
  final Song song;
  final double shade;
  final bool playing;
  final VoidCallback? onOpen;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final main = onOpen != null;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(23),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: main ? .31 : .19),
            blurRadius: main ? 13 : 7,
            offset: Offset(0, main ? 6 : 3),
          ),
        ],
      ),
      child: Material(
        borderRadius: BorderRadius.circular(23),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AlbumArt(url: song.imageUrl, accent: moodColor(song.category)),
            if (!main) ColoredBox(color: Colors.black.withValues(alpha: shade)),
            if (main) ...[
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Color(0x20000000),
                      Color(0xEC121014),
                    ],
                    stops: [.34, .50, 1],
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
                top: 13,
                left: 13,
                right: 66,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xDB1B1819),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Text(
                        song.category,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFFFFE9D9),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 10,
                right: 10,
                child: IconButton.filled(
                  onPressed: onPlay,
                  tooltip: playing
                      ? 'Pause ${song.title}'
                      : 'Play ${song.title}',
                  style: IconButton.styleFrom(
                    minimumSize: const Size(46, 46),
                    backgroundColor: SpotifyColors.accentFill,
                    foregroundColor: SpotifyColors.onFill,
                  ),
                  icon: AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
                    child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      key: ValueKey(playing),
                      size: 25,
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 15,
                left: 16,
                right: 16,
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
                          fontSize: 21,
                          height: 1.09,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFEEE2D7),
                          fontSize: 13,
                          height: 1.12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
