import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/song.dart';
import '../../recommendation/audio/audio_analysis_queue.dart';
import '../../recommendation/metadata_enricher.dart';
import '../../recommendation/models/audio_feature_models.dart';
import '../../recommendation/models/recommendation_models.dart';
import '../../recommendation/recommendation_config.dart';
import '../../recommendation/recommendation_engine.dart';
import '../../theme/spotify_theme.dart';

/// Hidden "Why This Song?" Debug Inspector for inspecting recommendation health,
/// active session memory, taste profile vectors, live weight tuning, and per-song
/// score breakdowns.
class RecommendationDebugScreen extends StatefulWidget {
  const RecommendationDebugScreen({
    super.key,
    required this.engine,
    required this.dayPhase,
    this.currentSongKey,
    this.audioAnalysisQueue,
    this.songsOverride,
    this.eventsOverride,
  });

  final RecommendationEngine engine;
  final String dayPhase;
  final String? currentSongKey;
  final AudioAnalysisQueue? audioAnalysisQueue;
  final List<Song>? songsOverride;
  final List<dynamic>? eventsOverride;

  @override
  State<RecommendationDebugScreen> createState() =>
      _RecommendationDebugScreenState();
}

class _RecommendationDebugScreenState extends State<RecommendationDebugScreen> {
  RecommendationDebugSnapshot? _snapshot;
  AudioAnalysisStats _audioStats = AudioAnalysisStats.empty;
  late RecommendationConfig _draftConfig;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _draftConfig = widget.engine.config;
    _refresh();
  }

  Future<void> _refresh() async {
    final snap = await widget.engine.getDebugSnapshot(
      currentSongKey: widget.currentSongKey,
      dayPhase: widget.dayPhase,
      songsOverride: widget.songsOverride,
      eventsOverride: widget.eventsOverride?.cast(),
    );
    var stats = AudioAnalysisStats.empty;
    if (widget.audioAnalysisQueue != null && widget.songsOverride == null) {
      try {
        stats = await widget.engine.db.getAudioAnalysisStats();
      } catch (e) {
        debugPrint('RecommendationDebug: Failed to get audio analysis stats: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      _snapshot = snap;
      _audioStats = stats;
      _loading = false;
    });
  }

  void _applyConfig(RecommendationConfig next) {
    setState(() {
      _draftConfig = next;
    });
    widget.engine.updateConfig(next);
    _refresh();
  }

  void _resetDefaults() {
    _applyConfig(RecommendationConfig.defaults);
  }

  Future<void> _copyConfigJson() async {
    final text = const JsonEncoder.withIndent('  ').convert(
      _draftConfig.toJson(),
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Copied recommendation config JSON')),
      );
  }

  void _resetSession() {
    widget.engine.resetSessionMemory();
    _refresh();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Session memory cleared')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snapshot;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Recommendation Inspector'),
        actions: [
          IconButton(
            tooltip: 'Refresh snapshot',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading || snap == null
          ? Center(
              child: CircularProgressIndicator(color: SpotifyColors.accent),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              children: [
                _HealthCard(health: snap.health),
                if (widget.audioAnalysisQueue != null) ...[
                  const SizedBox(height: 14),
                  _AudioAnalysisCard(
                    queue: widget.audioAnalysisQueue!,
                    stats: _audioStats,
                    onFinishedAction: _refresh,
                  ),
                ],
                const SizedBox(height: 14),
                _SessionProfileCard(
                  snapshot: snap,
                  onResetSession: _resetSession,
                ),
                const SizedBox(height: 14),
                _TuningCard(
                  config: _draftConfig,
                  catalogSize: snap.catalogSize,
                  elapsedMs: snap.elapsedMs,
                  onChanged: _applyConfig,
                  onResetDefaults: _resetDefaults,
                  onCopyJson: _copyConfigJson,
                ),
                const SizedBox(height: 14),
                _QueueBreakdownCard(
                  snapshot: snap,
                  audioFeatureProvider: widget.engine.audioFeatureProvider,
                ),
              ],
            ),
    );
  }
}

class _HealthCard extends StatelessWidget {
  const _HealthCard({required this.health});

  final RecommendationHealthMetrics health;

  String _pct(double ratio) => '${(ratio * 100).toStringAsFixed(1)}%';

  @override
  Widget build(BuildContext context) {
    final improving = health.earlySkipRateDelta <= 0;
    final deltaColor =
        improving ? const Color(0xFF34D399) : const Color(0xFFF87171);
    final deltaPrefix = health.earlySkipRateDelta > 0 ? '+' : '';

    return Card(
      color: SpotifyColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: SpotifyColors.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.monitor_heart_outlined,
                    size: 18, color: SpotifyColors.accent),
                const SizedBox(width: 8),
                Text(
                  '7-Day Recommendation Health',
                  style: TextStyle(
                    color: SpotifyColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '${health.totalPlays} plays',
                  style: TextStyle(
                    color: SpotifyColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _MetricPill(
                  label: 'Early Skip Rate',
                  value: _pct(health.earlySkipRate),
                  trailing:
                      '$deltaPrefix${(health.earlySkipRateDelta * 100).toStringAsFixed(1)}%',
                  trailingColor: deltaColor,
                ),
                _MetricPill(
                  label: 'Auto Skip Rate',
                  value: _pct(health.automaticEarlySkipRate),
                ),
                _MetricPill(
                  label: 'Completion Rate',
                  value: _pct(health.completionRate),
                ),
                _MetricPill(
                  label: 'Artist Diversity',
                  value: _pct(health.artistDiversityRatio),
                  trailing: '${health.uniqueArtistsPlayed} artists',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  const _MetricPill({
    required this.label,
    required this.value,
    this.trailing,
    this.trailingColor,
  });

  final String label;
  final String value;
  final String? trailing;
  final Color? trailingColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 152,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: SpotifyColors.elevated,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: SpotifyColors.textSecondary,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Text(
                value,
                style: TextStyle(
                  color: SpotifyColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    trailing!,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: trailingColor ?? SpotifyColors.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _SessionProfileCard extends StatelessWidget {
  const _SessionProfileCard({
    required this.snapshot,
    required this.onResetSession,
  });

  final RecommendationDebugSnapshot snapshot;
  final VoidCallback onResetSession;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: SpotifyColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: SpotifyColors.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.psychology_outlined,
                    size: 18, color: SpotifyColors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Session & Taste Vectors',
                    style: TextStyle(
                      color: SpotifyColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onResetSession,
                  child: const Text('Reset Session Memory'),
                ),
              ],
            ),
            Text(
              'session: ${snapshot.sessionId ?? "none"} • phase: ${snapshot.dayPhase} • hard skips: ${snapshot.hardSkippedCount}',
              style: TextStyle(
                color: SpotifyColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Top uLong tokens',
              style: TextStyle(
                color: SpotifyColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            _TokenChipWrap(tokens: snapshot.topLongTokens),
            const SizedBox(height: 10),
            Text(
              'Top uSession tokens',
              style: TextStyle(
                color: SpotifyColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            _TokenChipWrap(tokens: snapshot.topSessionTokens),
          ],
        ),
      ),
    );
  }
}

class _TokenChipWrap extends StatelessWidget {
  const _TokenChipWrap({required this.tokens});

  final List<MapEntry<String, double>> tokens;

  @override
  Widget build(BuildContext context) {
    if (tokens.isEmpty) {
      return Text(
        'No signal yet',
        style: TextStyle(color: SpotifyColors.textSecondary, fontSize: 12),
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final entry in tokens)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: (entry.value >= 0
                      ? const Color(0xFF10B981)
                      : const Color(0xFFEF4444))
                  .withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '${entry.key} ${entry.value >= 0 ? '+' : ''}${entry.value.toStringAsFixed(2)}',
              style: TextStyle(
                color: entry.value >= 0
                    ? const Color(0xFF34D399)
                    : const Color(0xFFF87171),
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}

class _TuningCard extends StatelessWidget {
  const _TuningCard({
    required this.config,
    required this.catalogSize,
    required this.elapsedMs,
    required this.onChanged,
    required this.onResetDefaults,
    required this.onCopyJson,
  });

  final RecommendationConfig config;
  final int catalogSize;
  final double elapsedMs;
  final ValueChanged<RecommendationConfig> onChanged;
  final VoidCallback onResetDefaults;
  final VoidCallback onCopyJson;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: SpotifyColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: SpotifyColors.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, size: 18, color: SpotifyColors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Live Weight Tuning',
                    style: TextStyle(
                      color: SpotifyColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  'Ranked $catalogSize tracks in ${elapsedMs.toStringAsFixed(1)} ms',
                  style: TextStyle(
                    color: SpotifyColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _WeightSlider(
              key: const ValueKey('slider-wLong'),
              label: 'wLong',
              value: config.normalLongWeight,
              min: 0,
              max: 1,
              onChanged: (v) => onChanged(config.copyWith(normalLongWeight: v)),
            ),
            _WeightSlider(
              key: const ValueKey('slider-wSession'),
              label: 'wSession',
              value: config.normalSessionWeight,
              min: 0,
              max: 1,
              onChanged: (v) =>
                  onChanged(config.copyWith(normalSessionWeight: v)),
            ),
            _WeightSlider(
              key: const ValueKey('slider-wDayPhase'),
              label: 'wDayPhase',
              value: config.normalDayPhaseWeight,
              min: 0,
              max: 1,
              onChanged: (v) =>
                  onChanged(config.copyWith(normalDayPhaseWeight: v)),
            ),
            _WeightSlider(
              key: const ValueKey('slider-wTransition'),
              label: 'wTransition',
              value: config.normalTransitionWeight,
              min: 0,
              max: 1,
              onChanged: (v) =>
                  onChanged(config.copyWith(normalTransitionWeight: v)),
            ),
            _WeightSlider(
              key: const ValueKey('slider-wUcb'),
              label: 'wUcb',
              value: config.normalUcbWeight,
              min: 0,
              max: 1,
              onChanged: (v) => onChanged(config.copyWith(normalUcbWeight: v)),
            ),
            _WeightSlider(
              key: const ValueKey('slider-likedBoost'),
              label: 'likedBoost',
              value: config.likedScoreBoost,
              min: 0,
              max: 0.4,
              onChanged: (v) => onChanged(config.copyWith(likedScoreBoost: v)),
            ),
            _WeightSlider(
              key: const ValueKey('slider-mmrLambda'),
              label: 'mmrLambda',
              value: config.mmrLambda,
              min: 0.1,
              max: 1.0,
              onChanged: (v) => onChanged(config.copyWith(mmrLambda: v)),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton(
                  onPressed: onResetDefaults,
                  child: const Text('Reset Defaults'),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: onCopyJson,
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Copy Config JSON'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WeightSlider extends StatelessWidget {
  const _WeightSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(
            label,
            style: TextStyle(
              color: SpotifyColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 42,
          child: Text(
            value.toStringAsFixed(2),
            textAlign: TextAlign.right,
            style: TextStyle(
              color: SpotifyColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _AudioAnalysisCard extends StatelessWidget {
  const _AudioAnalysisCard({
    required this.queue,
    required this.stats,
    required this.onFinishedAction,
  });

  final AudioAnalysisQueue queue;
  final AudioAnalysisStats stats;
  final VoidCallback onFinishedAction;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AudioAnalysisProgress>(
      valueListenable: queue.progressNotifier,
      builder: (context, progress, _) {
        return Card(
          color: SpotifyColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: SpotifyColors.divider),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.graphic_eq_rounded,
                        size: 18, color: SpotifyColors.accent),
                    const SizedBox(width: 8),
                    Text(
                      'Audio Features & DSP',
                      style: TextStyle(
                        color: SpotifyColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Analyzed ${stats.doneCount} / ${stats.totalLocalSongs} local tracks (${stats.failedCount} failed)',
                  style: TextStyle(
                    color: SpotifyColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                if (progress.isRunning) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: progress.total > 0 ? progress.fraction : null,
                    color: SpotifyColors.accent,
                  ),
                  if (progress.currentTrackTitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Scanning: ${progress.currentTrackTitle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: SpotifyColors.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      onPressed: progress.isRunning
                          ? null
                          : () {
                              queue
                                  .start(checkFileChanges: true)
                                  .whenComplete(onFinishedAction);
                            },
                      icon: const Icon(Icons.radar_rounded, size: 16),
                      label: const Text('Scan Local Audio'),
                    ),
                    OutlinedButton.icon(
                      onPressed: progress.isRunning || stats.failedCount == 0
                          ? null
                          : () {
                              queue.retryFailed().whenComplete(onFinishedAction);
                            },
                      icon: const Icon(Icons.replay_rounded, size: 16),
                      label: const Text('Retry Failed'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _QueueBreakdownCard extends StatelessWidget {
  const _QueueBreakdownCard({
    required this.snapshot,
    required this.audioFeatureProvider,
  });

  final RecommendationDebugSnapshot snapshot;
  final AudioFeatureProvider audioFeatureProvider;

  @override
  Widget build(BuildContext context) {
    final queue = snapshot.rankedQueue;
    return Card(
      color: SpotifyColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: SpotifyColors.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Top ${queue.length} Scored Queue',
              style: TextStyle(
                color: SpotifyColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < queue.length; i++) ...[
              _ScoredQueueTile(
                rank: i + 1,
                candidate: queue[i],
                labels: snapshot.enrichedBySongKey[queue[i].song.songKey],
                audio: audioFeatureProvider.featuresFor(queue[i].song.songKey),
              ),
              if (i < queue.length - 1) Divider(color: SpotifyColors.divider),
            ],
          ],
        ),
      ),
    );
  }
}

class _ScoredQueueTile extends StatelessWidget {
  const _ScoredQueueTile({
    required this.rank,
    required this.candidate,
    this.labels,
    this.audio,
  });

  final int rank;
  final ScoredCandidate candidate;
  final ({String moodLabel, String genreLabel})? labels;
  final LocalAudioFeatures? audio;

  @override
  Widget build(BuildContext context) {
    final b = candidate.scoreBreakdown;
    final moodText = labels?.moodLabel ?? candidate.song.mood;
    final genreText = labels?.genreLabel ?? candidate.song.genre;
    final tagLine = [moodText, genreText].where((s) => s.isNotEmpty).join(' • ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '#$rank',
                  style: TextStyle(
                    color: SpotifyColors.accent,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  '${candidate.song.title} — ${candidate.song.artist}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: SpotifyColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                candidate.finalScore.toStringAsFixed(3),
                style: TextStyle(
                  color: SpotifyColors.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          if (tagLine.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 24, top: 2),
              child: Text(
                tagLine,
                style: TextStyle(
                  color: SpotifyColors.textSecondary,
                  fontSize: 11,
                ),
              ),
            ),
          if (candidate.explanation.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 24, top: 2),
              child: Text(
                candidate.explanation,
                style: TextStyle(
                  color: SpotifyColors.accent,
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 24, top: 6),
            child: Wrap(
              spacing: 5,
              runSpacing: 4,
              children: [
                if (audio != null && audio!.bpm != null && audio!.bpmConfidence >= 0.20)
                  _TextPill('${audio!.bpm!.round()} BPM'),
                if (audio != null && audio!.energy != null)
                  _TextPill('E: ${audio!.energy!.toStringAsFixed(2)}'),
                if (audio == null)
                  const _TextPill('meta only'),
                _MiniChip('long', b['longSim'] ?? 0.0),
                _MiniChip('sess', b['sessionSim'] ?? 0.0),
                _MiniChip('phase', b['dayPhaseScore'] ?? 0.0),
                _MiniChip('trans', b['transitionScore'] ?? 0.0),
                _MiniChip('ucb', b['ucbBonus'] ?? 0.0),
                _MiniChip('like', b['likedBoost'] ?? 0.0),
                _MiniChip('mmr-', b['mmrPenalty'] ?? 0.0),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TextPill extends StatelessWidget {
  const _TextPill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: SpotifyColors.accentSurface,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: SpotifyColors.accent,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip(this.label, this.value);

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: SpotifyColors.elevated,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$label ${value.toStringAsFixed(2)}',
        style: TextStyle(
          color: SpotifyColors.textSecondary,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
