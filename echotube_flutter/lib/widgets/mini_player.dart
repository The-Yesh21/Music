import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/song.dart';
import '../screens/now_playing_screen.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';
import 'album_art.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final handler = controller.audioHandler;
    return ValueListenableBuilder<Song?>(
      valueListenable: handler.currentSongNotifier,
      builder: (context, current, _) {
        if (current == null) return const SizedBox.shrink();
        final song =
            controller.songs
                .where((s) => s.songKey == current.songKey)
                .firstOrNull ??
            current;
        final reduceMotion =
            MediaQuery.disableAnimationsOf(context) ||
            controller.isBatterySaver;
        final motion = reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 250);
        void expand() => openNowPlaying(
          context,
          controller,
          artworkTag: playbackArtworkTag(song.songKey),
        );

        return SafeArea(
          top: false,
          bottom: false,
          minimum: const EdgeInsets.fromLTRB(14, 2, 14, 0),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 556),
              child: ArtworkTint(
                url: song.imageUrl,
                fallback: moodColor(song.category),
                builder: (context, tint) => AnimatedContainer(
                  duration: motion,
                  decoration: ShapeDecoration(
                    color: ambientSurface(
                      tint,
                      SpotifyColors.surface,
                      strength: SpotifyColors.isDark ? .11 : .095,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: BorderSide(color: SpotifyColors.divider),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Material(
                    type: MaterialType.transparency,
                    child: StreamBuilder<bool>(
                      stream: handler.playingStream,
                      initialData: handler.isPlaying,
                      builder: (context, snapshot) {
                        final playing = snapshot.data ?? false;
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(9, 8, 6, 7),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Semantics(
                                      key: const ValueKey('expand-player'),
                                      button: true,
                                      label: 'Open Now Playing',
                                      child: GestureDetector(
                                        onVerticalDragEnd: (details) {
                                          if ((details.primaryVelocity ?? 0) <
                                              -120) {
                                            expand();
                                          }
                                        },
                                        child: InkWell(
                                          onTap: expand,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          child: Row(
                                            children: [
                                              HeroMode(
                                                enabled: !reduceMotion,
                                                child: Hero(
                                                  tag: playbackArtworkTag(
                                                    song.songKey,
                                                  ),
                                                  child: ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                    child: SizedBox.square(
                                                      dimension: 45,
                                                      child: AlbumArt(
                                                        url: song.imageUrl,
                                                        identity: song.songKey,
                                                        accent: moodColor(
                                                          song.category,
                                                        ),
                                                        decodeWidth: 128,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 9),
                                              Expanded(
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        vertical: 6,
                                                      ),
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        song.title,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .titleSmall
                                                            ?.copyWith(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                            ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        song.artist,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .bodySmall
                                                            ?.copyWith(
                                                              color: SpotifyColors
                                                                  .textSecondary,
                                                            ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (playing &&
                                      MediaQuery.sizeOf(context).width > 350)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 4),
                                      child: PlaybackMeter(
                                        playing: playing,
                                        still: reduceMotion,
                                      ),
                                    ),
                                  _control(
                                    tooltip: song.isLiked ? 'Unlike' : 'Like',
                                    onPressed: () =>
                                        controller.toggleLike(song),
                                    icon: AnimatedSwitcher(
                                      duration: motion,
                                      transitionBuilder: (child, animation) =>
                                          ScaleTransition(
                                            scale: Tween(
                                              begin: .74,
                                              end: 1.0,
                                            ).animate(animation),
                                            child: child,
                                          ),
                                      child: Icon(
                                        song.isLiked
                                            ? Icons.favorite_rounded
                                            : Icons.favorite_border_rounded,
                                        key: ValueKey(song.isLiked),
                                        size: 21,
                                        color: song.isLiked
                                            ? SpotifyColors.accent
                                            : SpotifyColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                  ValueListenableBuilder<bool>(
                                    valueListenable:
                                        handler.isResolvingNotifier,
                                    builder: (_, resolving, _) => _control(
                                      tooltip: resolving
                                          ? 'Preparing audio'
                                          : (playing ? 'Pause' : 'Play'),
                                      onPressed: resolving
                                          ? null
                                          : (playing
                                                ? handler.pause
                                                : handler.play),
                                      icon: AnimatedSwitcher(
                                        duration: motion,
                                        child: resolving
                                            ? const SizedBox.square(
                                                dimension: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : Icon(
                                                playing
                                                    ? Icons.pause_rounded
                                                    : Icons.play_arrow_rounded,
                                                key: ValueKey(playing),
                                                size: 26,
                                                color: SpotifyColors.onFill,
                                              ),
                                      ),
                                      emphasized: !resolving,
                                    ),
                                  ),
                                  _control(
                                    tooltip: 'Next track',
                                    onPressed: handler.skipToNext,
                                    icon: const Icon(
                                      Icons.skip_next_rounded,
                                      size: 23,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(
                              height: 3,
                              child: StreamBuilder<Duration?>(
                                stream: handler.durationStream,
                                builder: (context, duration) =>
                                    StreamBuilder<Duration>(
                                      stream: handler.positionStream,
                                      builder: (context, position) {
                                        final total =
                                            duration.data?.inMilliseconds ?? 0;
                                        final current =
                                            position.data?.inMilliseconds ?? 0;
                                        return LinearProgressIndicator(
                                          value: total > 0
                                              ? (current / total).clamp(
                                                  0.0,
                                                  1.0,
                                                )
                                              : 0,
                                          backgroundColor:
                                              SpotifyColors.divider,
                                          color: SpotifyColors.accent,
                                        );
                                      },
                                    ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _control({
    required String tooltip,
    required VoidCallback? onPressed,
    required Widget icon,
    bool emphasized = false,
  }) {
    return SizedBox.square(
      dimension: 44,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: emphasized
            ? DecoratedBox(
                decoration: BoxDecoration(
                  color: SpotifyColors.accentFill,
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: 38,
                  child: Center(child: icon),
                ),
              )
            : icon,
        padding: EdgeInsets.zero,
      ),
    );
  }
}

class PlaybackMeter extends StatefulWidget {
  const PlaybackMeter({super.key, required this.playing, required this.still});
  final bool playing;
  final bool still;

  @override
  State<PlaybackMeter> createState() => _PlaybackMeterState();
}

class _PlaybackMeterState extends State<PlaybackMeter>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 920),
  );

  void _update() {
    if (widget.playing && !widget.still) {
      if (!_phase.isAnimating) _phase.repeat();
    } else {
      _phase.stop();
      _phase.reset();
    }
  }

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(PlaybackMeter oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _phase,
          builder: (context, _) => Row(
            children: [
              for (var i = 0; i < 3; i++)
                Container(
                  width: 2,
                  height: widget.playing
                      ? 4 +
                            7 *
                                (.5 +
                                    .5 *
                                        math.sin(
                                          _phase.value * math.pi * 2 + i * 1.65,
                                        ))
                      : 3,
                  margin: const EdgeInsets.only(right: 2),
                  decoration: BoxDecoration(
                    color: widget.playing
                        ? SpotifyColors.accent
                        : SpotifyColors.textSecondary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
