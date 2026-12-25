import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/song.dart';
import '../services/audio_dsp_service.dart';
import '../services/taste_engine.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';
import '../widgets/album_art.dart';
import '../widgets/elastic_slider.dart';
import '../widgets/eq_preset_sheet.dart';
import '../widgets/sleep_timer_sheet.dart';

void openNowPlaying(
  BuildContext context,
  AppController controller, {
  String? artworkTag,
}) {
  final reduced =
      MediaQuery.disableAnimationsOf(context) || controller.isBatterySaver;
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      fullscreenDialog: true,
      transitionDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 420),
      reverseTransitionDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => NowPlayingScreen(
        controller: controller,
        artworkTag: reduced ? null : artworkTag,
      ),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, .065),
            end: Offset.zero,
          ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
          child: child,
        ),
      ),
    ),
  );
}

class NowPlayingScreen extends StatelessWidget {
  const NowPlayingScreen({
    super.key,
    required this.controller,
    this.artworkTag,
  });

  final AppController controller;
  final String? artworkTag;

  @override
  Widget build(BuildContext context) {
    final handler = controller.audioHandler;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return ValueListenableBuilder<Song?>(
          valueListenable: handler.currentSongNotifier,
          builder: (context, currentSong, _) {
            if (currentSong == null) {
              return const Scaffold(
                body: Center(child: Text('Nothing playing right now')),
              );
            }

            final liveSong =
                controller.songs
                    .where((s) => s.songKey == currentSong.songKey)
                    .firstOrNull ??
                currentSong;
            final accent = moodColor(liveSong.category);
            final progress = controller.downloadProgress[liveSong.songKey];

            return Stack(
              children: [
                Scaffold(
                  body: ArtworkTint(
                    url: liveSong.imageUrl,
                    fallback: accent,
                    builder: (context, tint) => AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 340),
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0, -.5),
                          radius: .84,
                          colors: [
                            ambientSurface(
                              tint,
                              SpotifyColors.scaffoldBackground,
                              strength: SpotifyColors.isDark ? .42 : .28,
                            ),
                            SpotifyColors.scaffoldBackground,
                          ],
                        ),
                      ),
                      child: SafeArea(
                        child: LayoutBuilder(
                          builder: (context, bounds) {
                            final wide =
                                bounds.maxWidth >= 580 &&
                                bounds.maxHeight < 620;
                            final width = math.min(
                              bounds.maxWidth - 42,
                              wide ? 870.0 : 500.0,
                            );
                            final extent = wide
                                ? math.min(300.0, width * .42)
                                : math.min(
                                    width - 10,
                                    (bounds.maxHeight * .42).clamp(
                                      170.0,
                                      415.0,
                                    ),
                                  );
                            final artwork = _AlbumArtwork(
                              key: ValueKey(liveSong.songKey),
                              song: liveSong,
                              extent: extent,
                              heroTag: artworkTag,
                              frequency: controller.frequencyStatusFor(
                                liveSong,
                              ),
                              sessionPlays: handler.sessionPlaysFor(
                                liveSong.songKey,
                              ),
                              accent: accent,
                            );
                            final controls = Column(
                              children: [
                                _TrackHeader(
                                  song: liveSong,
                                  controller: controller,
                                ),
                                const SizedBox(height: 10),
                                _SeekBar(controller: controller),
                                const SizedBox(height: 7),
                                _PlaybackControls(controller: controller),
                                const SizedBox(height: 11),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: SpotifyColors.surface,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 4,
                                    ),
                                    child: _BottomActions(
                                      song: liveSong,
                                      controller: controller,
                                      downloadProgress: progress,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                _TrackInsight(
                                  song: liveSong,
                                  controller: controller,
                                ),
                              ],
                            );
                            return SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 8,
                              ),
                              child: Center(
                                child: SizedBox(
                                  width: width,
                                  child: Column(
                                    children: [
                                      _TopBar(
                                        song: liveSong,
                                        controller: controller,
                                      ),
                                      const SizedBox(height: 14),
                                      if (wide)
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            artwork,
                                            const SizedBox(width: 23),
                                            Expanded(child: controls),
                                          ],
                                        )
                                      else ...[
                                        artwork,
                                        const SizedBox(height: 22),
                                        controls,
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                if (controller.isBatterySaver)
                  BatterySaverOverlay(onWake: controller.toggleBatterySaver),
              ],
            );
          },
        );
      },
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.song, required this.controller});

  final Song song;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final compact =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(13) > 18;
    return Row(
      children: [
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
          tooltip: 'Close',
        ),
        Expanded(
          child: Column(
            children: [
              Text(
                'NOW PLAYING',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: SpotifyColors.textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                song.category,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: SpotifyColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        ValueListenableBuilder<AudioQuality>(
          valueListenable: controller.audioHandler.qualityNotifier,
          builder: (context, quality, _) {
            final label = song.isDownloaded
                ? 'Offline'
                : audioQualityLabel(quality);
            return PopupMenuButton<AudioQuality>(
              tooltip: 'Audio Quality',
              color: SpotifyColors.elevated,
              onSelected: controller.setAudioQuality,
              itemBuilder: (_) => AudioQuality.values
                  .map(
                    (q) => PopupMenuItem<AudioQuality>(
                      value: q,
                      child: Row(
                        children: [
                          Icon(
                            q == quality
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            size: 18,
                            color: q == quality
                                ? SpotifyColors.accent
                                : SpotifyColors.textSecondary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              audioQualityLabel(q),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
              icon: compact ? const Icon(Icons.graphic_eq_rounded) : null,
              child: compact
                  ? null
                  : Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: SpotifyColors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: SpotifyColors.divider),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: SpotifyColors.textPrimary,
                        ),
                      ),
                    ),
            );
          },
        ),
        const SizedBox(width: 6),
        ListenableBuilder(
          listenable: controller.sleepTimer,
          builder: (context, _) {
            final snap = controller.sleepTimer.snapshot;
            final highlighted = snap.isCountingDown || snap.isFadingOut;
            final accentColor = highlighted
                ? SpotifyColors.accent
                : snap.isActive
                ? SpotifyColors.textPrimary
                : SpotifyColors.textSecondary;
            if (compact) {
              return IconButton(
                tooltip: snap.isActive
                    ? 'Sleep Timer (${snap.shortBadge})'
                    : 'Sleep Timer',
                color: accentColor,
                icon: const Icon(Icons.bedtime_outlined),
                onPressed: () => showSleepTimerSheet(context, controller),
              );
            }
            return Tooltip(
              message: snap.isActive
                  ? 'Sleep Timer (${snap.shortBadge})'
                  : 'Sleep Timer',
              child: InkWell(
                onTap: () => showSleepTimerSheet(context, controller),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: highlighted
                        ? SpotifyColors.accent.withValues(alpha: 0.16)
                        : SpotifyColors.elevated.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: highlighted
                          ? SpotifyColors.accent.withValues(alpha: 0.65)
                          : SpotifyColors.divider,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.bedtime_outlined,
                        size: 16,
                        color: accentColor,
                      ),
                      if (snap.shortBadge.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Text(
                          snap.shortBadge,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: accentColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _AlbumArtwork extends StatefulWidget {
  const _AlbumArtwork({
    super.key,
    required this.song,
    required this.frequency,
    required this.extent,
    this.heroTag,
    required this.sessionPlays,
    required this.accent,
  });

  final Song song;
  final SongFrequencyStatus frequency;
  final double extent;
  final String? heroTag;
  final int sessionPlays;
  final Color accent;

  @override
  State<_AlbumArtwork> createState() => _AlbumArtworkState();
}

class _AlbumArtworkState extends State<_AlbumArtwork> {
  bool _showBack = false;

  String _formatListenTotal(int ms) {
    final totalSec = ms ~/ 1000;
    if (totalSec < 60) return '${totalSec}s';
    final mins = totalSec ~/ 60;
    if (mins < 60) return '${mins}m';
    final hrs = mins ~/ 60;
    return '${hrs}h ${mins % 60}m';
  }

  String _formatLastPlayed(int? tsMs) {
    if (tsMs == null || tsMs <= 0) return 'First listen';
    final diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(tsMs),
    );
    if (diff.inMinutes < 2) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final extent = widget.extent;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      onTap: () => setState(() => _showBack = !_showBack),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: _showBack ? 1 : 0),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 350),
        curve: Curves.easeInOutCubic,
        builder: (context, value, _) {
          final angle = value * math.pi;
          final isBackVisible = value >= 0.5;
          final transform = Matrix4.identity()
            ..setEntry(3, 2, 0.0012)
            ..rotateY(angle);

          return Transform(
            alignment: Alignment.center,
            transform: transform,
            child: Container(
              width: extent,
              height: extent,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: SpotifyColors.isDark ? .32 : .13,
                    ),
                    blurRadius: 28,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: isBackVisible
                    ? Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()..rotateY(math.pi),
                        child: _buildBackCard(),
                      )
                    : _buildFrontCard(),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFrontCard() {
    final artwork = AlbumArt(
      url: widget.song.imageUrl,
      identity: widget.song.songKey,
      accent: widget.accent,
    );
    final plays = widget.song.playCount;
    final badgeText = plays == 0
        ? 'Stats'
        : plays == 1
        ? '1 play'
        : '$plays plays';
    final badgeColor = widget.frequency.isCapped
        ? SpotifyColors.accent
        : Colors.white;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.heroTag case final tag?)
          Hero(tag: tag, child: artwork)
        else
          artwork,
        Positioned(
          bottom: 12,
          right: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.68),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: badgeColor.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.insights_rounded, size: 15, color: badgeColor),
                const SizedBox(width: 5),
                Text(
                  badgeText,
                  style: TextStyle(
                    color: badgeColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBackCard() {
    final song = widget.song;
    final freq = widget.frequency;
    final guardColor = freq.isCapped
        ? Theme.of(context).colorScheme.error
        : SpotifyColors.accent;
    final usedRatio = (freq.recent24hPlays / freq.maxRepeatsPerWindow).clamp(
      0.0,
      1.0,
    );

    return Container(
      color: SpotifyColors.elevated,
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.insights_rounded, size: 16, color: widget.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'PLAY STATS & FREQUENCY',
                    style: TextStyle(
                      color: SpotifyColors.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                Icon(
                  Icons.flip_to_front_rounded,
                  size: 16,
                  color: SpotifyColors.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${song.playCount}',
                  style: TextStyle(
                    color: SpotifyColors.textPrimary,
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  song.playCount == 1 ? 'time played' : 'times played',
                  style: TextStyle(
                    color: SpotifyColors.textSecondary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: SpotifyColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: SpotifyColors.divider),
              ),
              child: Wrap(
                spacing: 10,
                runSpacing: 12,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  _StatMini(
                    label: 'Full Plays',
                    value: '${song.fullPlayCount}',
                  ),
                  _StatMini(
                    label: 'Early Skips',
                    value: '${song.earlySkipCount}',
                  ),
                  _StatMini(
                    label: 'Listen Time',
                    value: _formatListenTotal(song.totalListenMs),
                  ),
                  _StatMini(
                    label: 'Last Played',
                    value: _formatLastPlayed(song.lastPlayedAt),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 10,
              runSpacing: 6,
              children: [
                Text(
                  'Repeat guard',
                  style: TextStyle(
                    color: SpotifyColors.textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '24h: ${freq.recent24hPlays}/${freq.maxRepeatsPerWindow} • Session: ${widget.sessionPlays}/2',
                  style: TextStyle(
                    color: guardColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: usedRatio,
                minHeight: 6,
                backgroundColor: SpotifyColors.surface,
                valueColor: AlwaysStoppedAnimation<Color>(guardColor),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              freq.tierLabel,
              style: TextStyle(
                color: guardColor,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              freq.scienceNote,
              style: TextStyle(
                color: SpotifyColors.textSecondary,
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatMini extends StatelessWidget {
  const _StatMini({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: TextStyle(
            color: SpotifyColors.textPrimary,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(color: SpotifyColors.textSecondary, fontSize: 10),
        ),
      ],
    );
  }
}

class _TrackHeader extends StatelessWidget {
  const _TrackHeader({required this.song, required this.controller});

  final Song song;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: SpotifyColors.textPrimary,
                      fontSize: 27,
                      height: 1.12,
                      letterSpacing: -.7,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: SpotifyColors.textSecondary,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => controller.toggleLike(song),
              icon: Icon(
                song.isLiked ? Icons.favorite : Icons.favorite_border,
                color: song.isLiked
                    ? SpotifyColors.accent
                    : SpotifyColors.textPrimary,
                size: 28,
              ),
              tooltip: song.isLiked ? 'Unlike' : 'Like',
            ),
          ],
        ),
      ],
    );
  }
}

class _TrackInsight extends StatelessWidget {
  const _TrackInsight({required this.song, required this.controller});
  final Song song;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final insight = controller.insightFor(song);
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      leading: Icon(Icons.auto_graph_rounded, color: SpotifyColors.accent),
      childrenPadding: const EdgeInsets.only(bottom: 12),
      title: Text(
        'Track insight',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: SpotifyColors.elevated.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: insight.emotion.color.withValues(alpha: 0.45),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    insight.emotion.icon,
                    size: 14,
                    color: insight.emotion.color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${insight.feeling} • ${insight.intention}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: insight.emotion.color,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                insight.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: SpotifyColors.textSecondary,
                  fontSize: 11.5,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Mental benefit: ${insight.mentalBenefit}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: SpotifyColors.textPrimary.withValues(alpha: 0.85),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.controller});

  final AppController controller;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _dragValue;

  String _format(Duration d) {
    final totalSeconds = d.inSeconds;
    final minutes = (totalSeconds ~/ 60).toString();
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final handler = widget.controller.audioHandler;

    return StreamBuilder<Duration>(
      stream: handler.positionStream,
      initialData: Duration.zero,
      builder: (context, posSnap) {
        return StreamBuilder<Duration?>(
          stream: handler.durationStream,
          builder: (context, durSnap) {
            final position = posSnap.data ?? Duration.zero;
            final duration = durSnap.data ?? Duration.zero;
            final maxMs = duration.inMilliseconds.toDouble();
            final currentMs =
                _dragValue ??
                position.inMilliseconds.toDouble().clamp(
                  0.0,
                  maxMs > 0 ? maxMs : 1.0,
                );

            return Column(
              children: [
                ElasticSlider(
                  value: maxMs > 0 ? currentMs.clamp(0.0, maxMs) : 0.0,
                  min: 0.0,
                  max: maxMs > 0 ? maxMs : 1.0,
                  formatValue: (v) =>
                      _format(Duration(milliseconds: v.round())),
                  onChanged: maxMs > 0
                      ? (v) => setState(() => _dragValue = v)
                      : (_) {},
                  onChangeEnd: maxMs > 0
                      ? (v) {
                          setState(() => _dragValue = null);
                          handler.seek(Duration(milliseconds: v.round()));
                        }
                      : null,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _format(
                          _dragValue != null
                              ? Duration(milliseconds: _dragValue!.round())
                              : position,
                        ),
                        style: TextStyle(
                          color: SpotifyColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        _format(duration),
                        style: TextStyle(
                          color: SpotifyColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _PlaybackControls extends StatelessWidget {
  const _PlaybackControls({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final handler = controller.audioHandler;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: handler.isShuffleNotifier,
          builder: (context, isShuffle, _) {
            return IconButton(
              onPressed: handler.toggleShuffle,
              icon: Icon(
                Icons.shuffle_rounded,
                color: isShuffle
                    ? SpotifyColors.accent
                    : SpotifyColors.textSecondary,
                size: 24,
              ),
              tooltip: 'Shuffle',
            );
          },
        ),
        IconButton(
          onPressed: handler.skipToPrevious,
          icon: Icon(
            Icons.skip_previous_rounded,
            color: SpotifyColors.textPrimary,
            size: 38,
          ),
          tooltip: 'Previous',
        ),
        ValueListenableBuilder<bool>(
          valueListenable: handler.isResolvingNotifier,
          builder: (context, isResolving, _) {
            return StreamBuilder<bool>(
              stream: handler.playingStream,
              initialData: handler.isPlaying,
              builder: (context, snap) {
                final isPlaying = snap.data ?? false;
                return Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: SpotifyColors.accentFill,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: SpotifyColors.accent.withValues(alpha: .15),
                        blurRadius: 20,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: isResolving
                      ? const Padding(
                          padding: EdgeInsets.all(18),
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: Colors.black,
                          ),
                        )
                      : IconButton(
                          onPressed: () {
                            if (isPlaying) {
                              handler.pause();
                            } else {
                              handler.play();
                            }
                          },
                          icon: AnimatedSwitcher(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 130),
                            child: Icon(
                              isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              key: ValueKey(isPlaying),
                              color: SpotifyColors.onFill,
                              size: 36,
                            ),
                          ),
                          tooltip: isPlaying ? 'Pause' : 'Play',
                        ),
                );
              },
            );
          },
        ),
        IconButton(
          onPressed: handler.skipToNext,
          icon: Icon(
            Icons.skip_next_rounded,
            color: SpotifyColors.textPrimary,
            size: 38,
          ),
          tooltip: 'Next',
        ),
        ValueListenableBuilder<bool>(
          valueListenable: handler.isAutoplayNotifier,
          builder: (context, isAutoplay, _) {
            return IconButton(
              onPressed: handler.toggleAutoplay,
              icon: Icon(
                Icons.all_inclusive_rounded,
                color: isAutoplay
                    ? SpotifyColors.accent
                    : SpotifyColors.textSecondary,
                size: 24,
              ),
              tooltip: 'Autoplay',
            );
          },
        ),
      ],
    );
  }
}

class _BottomActions extends StatelessWidget {
  const _BottomActions({
    required this.song,
    required this.controller,
    required this.downloadProgress,
  });

  final Song song;
  final AppController controller;
  final double? downloadProgress;

  @override
  Widget build(BuildContext context) {
    return IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.all(6),
          minimumSize: const Size(36, 36),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
        if (downloadProgress != null)
          SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  value: downloadProgress! > 0 ? downloadProgress : null,
                  strokeWidth: 2.5,
                  color: SpotifyColors.accent,
                ),
              ),
            ),
          )
        else
          IconButton(
            onPressed: () async {
              if (song.isDownloaded) {
                await controller.deleteDownload(song);
              } else {
                await controller.downloadSong(song);
              }
            },
            icon: Icon(
              song.isDownloaded
                  ? Icons.download_done_rounded
                  : Icons.download_for_offline_outlined,
              color: song.isDownloaded
                  ? SpotifyColors.accent
                  : SpotifyColors.textSecondary,
            ),
            tooltip: song.isDownloaded ? 'Remove offline download' : 'Download',
          ),
        IconButton(
          onPressed: () => _showQueueSheet(context),
          icon: Icon(
            Icons.queue_music_rounded,
            color: SpotifyColors.textSecondary,
          ),
          tooltip: 'Queue',
        ),
        IconButton(
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            await controller.handleNotFeelingThis(song);
            if (!messenger.mounted) return;
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(
                  content: Text('Got it — tuning your next tracks'),
                ),
              );
          },
          icon: Icon(
            Icons.thumb_down_off_alt_rounded,
            color: SpotifyColors.textSecondary,
          ),
          tooltip: 'Not feeling this',
        ),
        IconButton(
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            await controller.removeSong(song);
            if (!messenger.mounted) return;
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text('Removed "${song.title}" from your library'),
                  action: SnackBarAction(
                    label: 'UNDO',
                    onPressed: () => controller.restoreSong(song),
                  ),
                ),
              );
          },
          icon: Icon(
            Icons.playlist_remove_rounded,
            color: const Color(0xFFEF4444).withValues(alpha: 0.9),
          ),
          tooltip: 'Remove from Library',
        ),
        ValueListenableBuilder<EqPreset>(
          valueListenable: controller.audioHandler.dsp.presetNotifier,
          builder: (context, preset, _) {
            final active = preset != EqPreset.flat;
            return IconButton(
              tooltip: 'Equalizer · ${preset.shortLabel}',
              onPressed: () => showEqPresetSheet(context, controller),
              color: active
                  ? SpotifyColors.accent
                  : SpotifyColors.textSecondary,
              icon: const Icon(Icons.tune_rounded),
            );
          },
        ),
        IconButton(
          onPressed: controller.toggleBatterySaver,
          icon: Icon(
            Icons.battery_saver_rounded,
            color: controller.isBatterySaver
                ? SpotifyColors.accent
                : SpotifyColors.textSecondary,
          ),
          tooltip: 'OLED Battery Saver',
        ),
      ],
      ),
    );
  }

  void _showQueueSheet(BuildContext context) {
    final handler = controller.audioHandler;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.55,
          maxChildSize: 0.85,
          minChildSize: 0.35,
          builder: (_, scrollController) {
            return ValueListenableBuilder<List<Song>>(
              valueListenable: handler.queueNotifier,
              builder: (_, queue, _) {
                final currentKey = handler.currentSongNotifier.value?.songKey;
                return Column(
                  children: [
                    SizedBox(height: 12),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: SpotifyColors.textSecondary.withValues(
                          alpha: 0.4,
                        ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            const Text(
                              'Up Next',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${queue.length} tracks',
                              style: TextStyle(
                                color: SpotifyColors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: queue.isEmpty
                          ? Center(
                              child: Text(
                                'Queue is empty',
                                style: TextStyle(
                                  color: SpotifyColors.textSecondary,
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: scrollController,
                              itemCount: queue.length,
                              itemBuilder: (_, index) {
                                final item = queue[index];
                                final isCurrent = item.songKey == currentKey;
                                return ListTile(
                                  leading: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: SizedBox.square(
                                      dimension: 48,
                                      child: AlbumArt(
                                        url: item.imageUrl,
                                        identity: item.songKey,
                                        accent: moodColor(item.category),
                                        decodeWidth: 144,
                                      ),
                                    ),
                                  ),
                                  trailing: isCurrent
                                      ? Icon(
                                          Icons.graphic_eq_rounded,
                                          color: SpotifyColors.accent,
                                        )
                                      : null,
                                  title: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isCurrent
                                          ? SpotifyColors.accent
                                          : SpotifyColors.textPrimary,
                                      fontWeight: isCurrent
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  subtitle: Text(
                                    item.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: SpotifyColors.textSecondary,
                                    ),
                                  ),
                                  onTap: () {
                                    handler.playQueuedSong(index);
                                    Navigator.of(ctx).pop();
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

class BatterySaverOverlay extends StatelessWidget {
  const BatterySaverOverlay({super.key, required this.onWake});

  final VoidCallback onWake;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onWake,
        child: Container(
          color: Colors.black,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.nights_stay_outlined,
                color: Colors.white.withValues(alpha: 0.35),
                size: 40,
              ),
              const SizedBox(height: 16),
              Text(
                'Music keeps playing.\nTap anywhere to wake.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.45),
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  height: 1.5,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
