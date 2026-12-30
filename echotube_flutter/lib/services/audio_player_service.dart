import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../data/database_helper.dart';
import '../models/song.dart';
import '../models/song_identity.dart';
import 'audio_dsp_service.dart';
import 'google_drive_audio_service.dart';
import 'jiosaavn_service.dart';
import 'taste_engine.dart';

// Simple LRU Set for tracking pre-resolving keys with max size
class _LruSet<T> {
  final int maxSize;
  final Set<T> _set = {};
  final List<T> _order = [];

  _LruSet({required this.maxSize});

  bool contains(T value) => _set.contains(value);

  void add(T value) {
    if (_set.contains(value)) {
      _order.remove(value);
    } else if (_set.length >= maxSize) {
      final oldest = _order.removeAt(0);
      _set.remove(oldest);
    }
    _set.add(value);
    _order.add(value);
  }

  void remove(T value) {
    _set.remove(value);
    _order.remove(value);
  }

  void clear() {
    _set.clear();
    _order.clear();
  }

  int get length => _set.length;
}

class EchoTubeAudioHandler extends BaseAudioHandler
    with SeekHandler, QueueHandler {
  static const int _maxAutoSkipFailures = 5;

  final DatabaseHelper db;
  final JioSaavnService jiosaavn;
  final AudioDspService dsp;
  late final AudioPlayer _player;
  final Random _random = Random();

  final ValueNotifier<Song?> currentSongNotifier = ValueNotifier<Song?>(null);
  final ValueNotifier<List<Song>> queueNotifier = ValueNotifier<List<Song>>([]);
  final ValueNotifier<bool> isShuffleNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isAutoplayNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<AudioQuality> qualityNotifier =
      ValueNotifier<AudioQuality>(AudioQuality.high);
  final ValueNotifier<bool> isResolvingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<String?> errorNotifier = ValueNotifier<String?>(null);
  final ValueNotifier<int> historyRevision = ValueNotifier<int>(0);

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<bool> get playingStream => _player.playingStream;
  bool get isPlaying => _player.playing;

  List<Song> _originalQueue = const [];
  int _currentIndex = -1;
  int _loadGeneration = 0;
  int _autoSkipCount = 0;
  bool _telemetryFlushedForCurrentSong = false;
  List<Song> Function()? recommendedQueue;
  List<Song> Function(List<Song> candidates, Song? current)? rankUpcoming;
  Future<ListeningContextEvent> Function(
    ListeningContextEvent event, {
    required bool isEarlySkip,
    required bool isFullPlay,
  })? onRecordListenOutcome;
  Future<List<Song>> Function(
    int remainingQueueLength,
    String? lastQueuedKey,
    Set<String> currentQueueKeys,
  )? onAutoplayRefillNeeded;
  bool _isRefillingAutoplay = false;
  ListeningContextEvent? latestListeningEvent;
  PlaybackSource _queueSource = PlaybackSource.library;
  PlaybackSource _playbackSource = PlaybackSource.library;
  bool _adaptiveQueue = false;
  bool _automatic = false;
  bool _manualReplay = false;
  final Stopwatch _listeningTime = Stopwatch();
  bool _sourceReadyForTelemetry = false;
  // LRU set with max 20 entries to prevent unbounded growth
  final _LruSet<String> _preResolvingKeys = _LruSet(maxSize: 20);
  final Map<String, int> _sessionPlayCounts = <String, int>{};

  int sessionPlaysFor(String songKey) => _sessionPlayCounts[songKey] ?? 0;

  static int? pickNextUncappedIndex({
    required List<Song> queue,
    required int currentIndex,
    required Map<String, int> sessionPlayCounts,
    int maxRepeats = TasteEngine.maxRepeatsPerWindow,
  }) {
    if (queue.isEmpty) return null;
    for (var offset = 1; offset <= queue.length; offset++) {
      final candidateIdx = (currentIndex + offset) % queue.length;
      final key = queue[candidateIdx].songKey;
      if ((sessionPlayCounts[key] ?? 0) < maxRepeats) {
        return candidateIdx;
      }
    }
    return null;
  }

  late final StreamSubscription<PlaybackEvent> _playbackEventSub;
  late final StreamSubscription<PlayerState> _playerStateSub;
  late final StreamSubscription<Duration?> _durationSub;

  EchoTubeAudioHandler(this.db, this.jiosaavn, {AudioDspService? dspService})
    : dsp = dspService ?? AudioDspService.instance {
    _player = AudioPlayer(
      androidApplyAudioAttributes: true,
      audioPipeline: dsp.createPipeline(),
    );
    unawaited(dsp.initPreferences());
    _initAudioSession();
    _playbackEventSub = _player.playbackEventStream.listen(
      (_) => _broadcastPlaybackState(),
      onError: (Object error, StackTrace _) {
        if (_sourceReadyForTelemetry) {
          _flushListenTelemetry(PlaybackEndReason.error);
        }
        errorNotifier.value = error.toString();
      },
    );
    _playerStateSub = _player.playerStateStream.listen(_handlePlayerState);
    _durationSub = _player.durationStream.listen((duration) {
      final current = mediaItem.value;
      if (current != null && duration != null && current.duration != duration) {
        mediaItem.add(current.copyWith(duration: duration));
        _broadcastPlaybackState();
      }
    });
  }

  Future<void> _initAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(
      const AudioSessionConfiguration.music().copyWith(
        androidAudioAttributes: const AndroidAudioAttributes(
          contentType: AndroidAudioContentType.music,
          usage: AndroidAudioUsage.media,
        ),
      ),
    );
  }

  Future<void> playQueue(
    List<Song> songs, {
    int startIndex = 0,
    bool automatic = false,
    bool shuffle = false,
    PlaybackSource source = PlaybackSource.library,
  }) async {
    if (songs.isEmpty) return;
    final selected = SongIdentity(songs[startIndex.clamp(0, songs.length - 1)]);
    songs = SongIdentity.visibleLibrary(songs);
    if (songs.isEmpty) return;
    final selectedIndex = songs.indexWhere(
      (song) => selected.matches(SongIdentity(song)),
    );
    startIndex = selectedIndex < 0 ? 0 : selectedIndex;

    _adaptiveQueue =
        source == PlaybackSource.recommendation ||
        source == PlaybackSource.search ||
        (automatic && source != PlaybackSource.peaceful);
    _queueSource = source;
    _originalQueue = List<Song>.unmodifiable(songs);
    isShuffleNotifier.value = shuffle;

    List<Song> activeQueue;
    int targetIndex;
    if (shuffle) {
      final clampedStart = startIndex.clamp(0, songs.length - 1);
      final chosen = songs[clampedStart];
      final rest = List<Song>.from(songs)..removeAt(clampedStart);
      rest.shuffle(_random);
      activeQueue = <Song>[chosen, ...rest];
      targetIndex = 0;
    } else {
      activeQueue = List<Song>.from(songs);
      targetIndex = startIndex.clamp(0, activeQueue.length - 1);
    }

    final current = currentSongNotifier.value;
    if (current != null) {
      _flushListenTelemetry(PlaybackEndReason.replaced);
    }
    // Reset auto-skip counter on new queue
    _autoSkipCount = 0;

    _setQueue(activeQueue);
    await _loadAndPlayAtIndex(targetIndex, automatic: automatic);
  }

  Future<void> playSong(
    Song song, {
    List<Song>? contextQueue,
    PlaybackSource source = PlaybackSource.library,
  }) async {
    if (contextQueue != null && contextQueue.isNotEmpty) {
      final idx = contextQueue.indexWhere((s) => s.songKey == song.songKey);
      if (idx >= 0) {
        await playQueue(
          contextQueue,
          startIndex: idx,
          shuffle: isShuffleNotifier.value,
          source: source,
        );
        return;
      }
    }

    final existingIdx = queueNotifier.value.indexWhere(
      (s) => s.songKey == song.songKey,
    );
    if (existingIdx >= 0) {
      _flushListenTelemetry(PlaybackEndReason.replaced);
      _autoSkipCount = 0;
      await _loadAndPlayAtIndex(existingIdx, source: source);
      return;
    }

    await playQueue(
      <Song>[song],
      startIndex: 0,
      shuffle: false,
      source: source,
    );
  }

  Future<void> setQuality(AudioQuality quality) async {
    if (qualityNotifier.value == quality) return;
    qualityNotifier.value = quality;

    final current = currentSongNotifier.value;
    if (current == null) return;

    // Downloaded files and Google Drive full mixes do not swap bitrates via JioSaavn.
    final localPath = current.localAudioPath;
    if (localPath != null &&
        localPath.isNotEmpty &&
        File(localPath).existsSync()) {
      return;
    }
    if ((current.streamUrl ?? '').contains('googleapis.com/drive/v3/files/') ||
        current.songKey.startsWith('gdrive::')) {
      return;
    }

    final position = _player.position;
    final wasPlaying = _player.playing;
    isResolvingNotifier.value = true;
    try {
      final track = await jiosaavn.resolveTrackForSong(current);
      final url = track?.bestUrlForQuality(quality);
      if (url == null || url.isEmpty) return;

      final updated = current.copyWith(
        streamUrl: url,
        imageUrl: (current.imageUrl == null || current.imageUrl!.isEmpty)
            ? track?.imageUrl
            : current.imageUrl,
      );
      _updateSongInQueue(updated);
      await db.updateStreamAndImage(
        updated.songKey,
        streamUrl: updated.streamUrl,
        imageUrl: updated.imageUrl,
      );

      await _player.setAudioSource(
        AudioSource.uri(Uri.parse(url)),
        initialPosition: position,
      );
      if (wasPlaying) {
        await _player.play();
      }
    } catch (e) {
      errorNotifier.value = e.toString();
    } finally {
      isResolvingNotifier.value = false;
    }
  }

  void toggleShuffle() {
    final nextShuffle = !isShuffleNotifier.value;
    isShuffleNotifier.value = nextShuffle;

    final current = currentSongNotifier.value;
    if (_originalQueue.isEmpty) return;

    if (nextShuffle) {
      final rest =
          _originalQueue
              .where((s) => current == null || s.songKey != current.songKey)
              .toList()
            ..shuffle(_random);
      final nextQueue = current != null ? <Song>[current, ...rest] : rest;
      _setQueue(nextQueue);
      _currentIndex = current != null ? 0 : -1;
    } else {
      final restored = List<Song>.from(_originalQueue);
      _setQueue(restored);
      _currentIndex = current != null
          ? restored.indexWhere((s) => s.songKey == current.songKey)
          : -1;
    }
    _broadcastPlaybackState();
  }

  void queueAsNext(Song song) {
    final current = currentSongNotifier.value;
    if (current == null) {
      unawaited(playSong(song));
      return;
    }
    final target = SongIdentity(song);
    if (target.matches(SongIdentity(current))) return;

    List<Song> insertAfterCurrent(List<Song> songs) {
      final updated = songs
          .where((item) => !target.matches(SongIdentity(item)))
          .toList();
      final index = updated.indexWhere(
        (item) => item.songKey == current.songKey,
      );
      updated.insert(index < 0 ? 0 : index + 1, song);
      return updated;
    }

    _originalQueue = List.unmodifiable(insertAfterCurrent(_originalQueue));
    final updated = insertAfterCurrent(queueNotifier.value);
    _currentIndex = updated.indexWhere(
      (item) => item.songKey == current.songKey,
    );
    _setQueue(updated);
    _broadcastPlaybackState();
  }

  Future<void> removeRecordingFromQueue(SongIdentity target) async {
    bool matches(Song song) => target.matches(SongIdentity(song));
    final current = currentSongNotifier.value;
    final active = queueNotifier.value;
    final kept = active.where((song) => !matches(song)).toList();
    _originalQueue = List.unmodifiable(
      _originalQueue.where((song) => !matches(song)),
    );

    if (current == null || !matches(current)) {
      _currentIndex = kept.indexWhere(
        (song) => song.songKey == current?.songKey,
      );
      _setQueue(kept);
      _broadcastPlaybackState();
      return;
    }

    final keepPlaying = _player.playing || isResolvingNotifier.value;
    final nextIndex = active
        .take(_currentIndex < 0 ? 0 : _currentIndex)
        .where((song) => !matches(song))
        .length;
    _flushListenTelemetry(PlaybackEndReason.stopped);
    _autoSkipCount = 0;
    _currentIndex = -1;
    _setQueue(kept);
    if (kept.isNotEmpty && keepPlaying) {
      await _loadAndPlayAtIndex(nextIndex % kept.length);
    } else {
      final stopping = stop();
      currentSongNotifier.value = null;
      mediaItem.add(null);
      await stopping;
    }
  }

  void toggleAutoplay() {
    isAutoplayNotifier.value = !isAutoplayNotifier.value;
  }

  @override
  Future<void> play() async {
    await _restoreVolumeIfNeeded();
    if (_telemetryFlushedForCurrentSong &&
        _player.processingState == ProcessingState.ready &&
        currentSongNotifier.value != null) {
      _telemetryFlushedForCurrentSong = false;
      _sourceReadyForTelemetry = true;
      _automatic = false;
      _listeningTime.reset();
    }
    return _player.play();
  }

  @override
  Future<void> pause() {
    _fadeGeneration++;
    return _player.pause();
  }

  int _fadeGeneration = 0;
  bool _volumeDimmed = false;

  Future<void> _restoreVolumeIfNeeded() async {
    if (!_volumeDimmed) return;
    _volumeDimmed = false;
    try {
      await _player.setVolume(1.0);
    } catch (_) {
      // Player may be disposing.
    }
  }

  /// Smoothly lowers playback volume over [duration] and pauses once finished.
  /// Returns `true` if playback was paused by the fade, or `false` if cancelled
  /// (for example because the user woke the phone or stopped playback manually).
  Future<bool> fadeOutAndPause({
    Duration duration = const Duration(seconds: 20),
    bool Function()? shouldCancel,
    int steps = 20,
  }) async {
    if (!_player.playing) return false;
    final gen = ++_fadeGeneration;
    _volumeDimmed = true;
    final safeSteps = steps < 1 ? 1 : steps;
    final stepDelay = Duration(
      milliseconds: (duration.inMilliseconds / safeSteps).round().clamp(
        1,
        2000,
      ),
    );

    try {
      for (var i = 1; i <= safeSteps; i++) {
        if (gen != _fadeGeneration ||
            !_player.playing ||
            (shouldCancel?.call() ?? false)) {
          await _restoreVolumeIfNeeded();
          return false;
        }
        final nextVolume = (1.0 - (i / safeSteps)).clamp(0.0, 1.0);
        await _player.setVolume(nextVolume);
        await Future<void>.delayed(stepDelay);
      }

      if (gen != _fadeGeneration || (shouldCancel?.call() ?? false)) {
        await _restoreVolumeIfNeeded();
        return false;
      }

      final playbackGeneration = _loadGeneration;
      await _player.pause();
      if (playbackGeneration == _loadGeneration) {
        _flushListenTelemetry(PlaybackEndReason.sleepTimer);
      }
      await _restoreVolumeIfNeeded();
      _broadcastPlaybackState();
      return true;
    } catch (_) {
      await _restoreVolumeIfNeeded();
      return false;
    }
  }

  void cancelFadeOut() {
    _fadeGeneration++;
    unawaited(_restoreVolumeIfNeeded());
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext({bool fromAutoplay = false}) async {
    if (queueNotifier.value.isEmpty) return;
    if (!fromAutoplay) _flushListenTelemetry(PlaybackEndReason.skipped);
    refreshAdaptiveQueue();
    final q = queueNotifier.value;

    if (!fromAutoplay) {
      // Reset auto-skip counter on manual skip
      _autoSkipCount = 0;
      final nextIndex = (_currentIndex + 1) % q.length;
      await _loadAndPlayAtIndex(nextIndex);
      maybeRefillAutoplay();
      return;
    }

    // Refresh only the app-generated queue. Explicit playlists retain their order.
    if (_adaptiveQueue &&
        !isShuffleNotifier.value &&
        _currentIndex == q.length - 1) {
      final next = recommendedQueue
          ?.call()
          .where(
            (song) =>
                song.songKey != currentSongNotifier.value?.songKey &&
                sessionPlaysFor(song.songKey) < TasteEngine.maxRepeatsPerWindow,
          )
          .toList();
      if (next != null && next.isNotEmpty) {
        await playQueue(
          next,
          automatic: true,
          source: PlaybackSource.recommendation,
        );
        return;
      }
    }
    final nextIndex = pickNextUncappedIndex(
      queue: q,
      currentIndex: _currentIndex,
      sessionPlayCounts: _sessionPlayCounts,
    );
    if (nextIndex == null) {
      await _player.pause();
      await _player.seek(Duration.zero);
      errorNotifier.value =
          'Queue stopped after 2 repeats per song to protect freshness.';
      _broadcastPlaybackState();
      return;
    }
    await _loadAndPlayAtIndex(nextIndex, automatic: true);
    maybeRefillAutoplay();
  }

  @override
  Future<void> skipToPrevious() async {
    final q = queueNotifier.value;
    if (q.isEmpty) return;

    if (_player.position > const Duration(seconds: 3)) {
      _manualReplay = true;
      _automatic = false;
      await _player.seek(Duration.zero);
      return;
    }

    _flushListenTelemetry(PlaybackEndReason.skipped);
    // Reset auto-skip counter on manual skip
    _autoSkipCount = 0;
    final prevIndex = (_currentIndex - 1 + q.length) % q.length;
    await _loadAndPlayAtIndex(prevIndex);
  }

  @override
  Future<void> stop() async {
    _fadeGeneration++;
    _loadGeneration++;
    isResolvingNotifier.value = false;
    _flushListenTelemetry(PlaybackEndReason.stopped);
    await _player.stop();
    await _restoreVolumeIfNeeded();
    _broadcastPlaybackState();
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    // Stop playback and tear down the foreground service when the user
    // swipes the app away from Recents, while keeping background playback
    // active when the screen is locked or another app is opened.
    await stop();
    await super.onTaskRemoved();
  }

  void _handlePlayerState(PlayerState state) {
    _broadcastPlaybackState();
    if (_sourceReadyForTelemetry &&
        state.playing &&
        state.processingState == ProcessingState.ready) {
      _listeningTime.start();
    } else {
      _listeningTime.stop();
    }
    if (_sourceReadyForTelemetry &&
        state.processingState == ProcessingState.completed) {
      _flushListenTelemetry(PlaybackEndReason.completed);
      if (isAutoplayNotifier.value) {
        unawaited(skipToNext(fromAutoplay: true));
      }
    }
  }

  void _flushListenTelemetry(PlaybackEndReason reason) {
    if (_telemetryFlushedForCurrentSong) return;
    _telemetryFlushedForCurrentSong = true;
    _sourceReadyForTelemetry = false;
    _listeningTime.stop();

    final current = currentSongNotifier.value;
    if (current == null) return;

    final listenedMs = _listeningTime.elapsedMilliseconds;
    final completed = reason == PlaybackEndReason.completed;
    if (listenedMs < 500 && !completed && reason != PlaybackEndReason.error) {
      return;
    }

    final durationMs = _player.duration?.inMilliseconds ?? 0;
    final skipped = reason == PlaybackEndReason.skipped;
    final isEarlySkip =
        skipped &&
        TasteEngine.listenScore(
              listenedMs: listenedMs,
              durationMs: durationMs,
              skipped: true,
            ) <
            0;
    final isFullPlay =
        reason != PlaybackEndReason.error &&
        reason != PlaybackEndReason.sleepTimer &&
        (durationMs > 0 ? listenedMs >= durationMs * .8 : completed);
    final now = DateTime.now();
    final event = ListeningContextEvent(
      songKey: current.songKey,
      dayPhase: TasteEngine.instance.currentDayPhase(now: now).name,
      hourOfDay: now.hour,
      listenedMs: listenedMs,
      durationMs: durationMs,
      automatic: _automatic,
      source: _playbackSource,
      endReason: reason,
      wasEarlySkip: isEarlySkip,
      wasRepeat: _manualReplay,
      playedAt: now.millisecondsSinceEpoch,
    );
    latestListeningEvent = event;
    final recorder = onRecordListenOutcome;
    unawaited(
      (recorder != null
              ? recorder(
                  event,
                  isEarlySkip: isEarlySkip,
                  isFullPlay: isFullPlay,
                ).then((enriched) {
                  latestListeningEvent = enriched;
                })
              : db.recordListenOutcome(
                  current.songKey,
                  listenedMs: listenedMs,
                  isEarlySkip: isEarlySkip,
                  isFullPlay: isFullPlay,
                  event: event,
                ))
          .then((_) {
            historyRevision.value++;
          }),
    );

    final updated = current.copyWith(
      totalListenMs: current.totalListenMs + listenedMs,
      earlySkipCount: current.earlySkipCount + (isEarlySkip ? 1 : 0),
      fullPlayCount: current.fullPlayCount + (isFullPlay ? 1 : 0),
    );
    _updateSongInQueue(updated);
  }

  /// Appends new tracks seamlessly to the tail of the active queue without
  /// interrupting the currently playing track.
  void appendToQueue(List<Song> additions) {
    if (additions.isEmpty) return;
    final current = queueNotifier.value;
    final existingKeys = current.map((s) => s.songKey).toSet();
    final unique = additions
        .where((s) => !existingKeys.contains(s.songKey))
        .toList();
    if (unique.isEmpty) return;
    _originalQueue = List.unmodifiable([..._originalQueue, ...unique]);
    _setQueue([...current, ...unique]);
    _broadcastPlaybackState();
  }

  /// Replaces the upcoming queue tail after the current track (used after a
  /// live "Not Feeling This" vibe pivot).
  void replaceUpcomingQueue(List<Song> nextTracks) {
    final current = queueNotifier.value;
    final keepHead =
        _currentIndex >= 0 && _currentIndex < current.length
            ? current.take(_currentIndex + 1).toList()
            : <Song>[];
    final headKeys = keepHead.map((s) => s.songKey).toSet();
    final tail = nextTracks
        .where((s) => !headKeys.contains(s.songKey))
        .toList();
    final combined = [...keepHead, ...tail];
    _originalQueue = List.unmodifiable(combined);
    _setQueue(combined);
    _broadcastPlaybackState();
  }

  /// Triggers an async autoplay refill when autoplay is enabled and `<= 2`
  /// tracks remain ahead of the active item.
  void maybeRefillAutoplay() {
    final refill = onAutoplayRefillNeeded;
    if (refill == null || !isAutoplayNotifier.value || _isRefillingAutoplay) {
      return;
    }
    final q = queueNotifier.value;
    if (_currentIndex < 0 || q.isEmpty) return;
    final remaining = (q.length - 1) - _currentIndex;
    if (remaining > 2) return;

    _isRefillingAutoplay = true;
    final lastKey = q.last.songKey;
    final keys = q.map((s) => s.songKey).toSet();
    unawaited(
      refill(remaining, lastKey, keys)
          .then((more) {
            if (more.isNotEmpty) appendToQueue(more);
          })
          .catchError((_) {})
          .whenComplete(() {
            _isRefillingAutoplay = false;
          }),
    );
  }

  void refreshAdaptiveQueue() {
    final rank = rankUpcoming;
    final q = queueNotifier.value;
    if (!_adaptiveQueue ||
        isShuffleNotifier.value ||
        rank == null ||
        _currentIndex < 0 ||
        _currentIndex + 2 >= q.length) {
      return;
    }
    final tail = q.skip(_currentIndex + 1).toList();
    final ranked = rank(tail, currentSongNotifier.value);
    if (listEquals(tail, ranked)) return;
    _setQueue([...q.take(_currentIndex + 1), ...ranked]);
  }

  Future<void> playQueuedSong(int index) async {
    final songs = queueNotifier.value;
    if (index < 0 || index >= songs.length) return;
    final song = songs[index];
    await db.insertSongIfMissing(song);
    final target = queueNotifier.value.indexWhere(
      (queued) => queued.songKey == song.songKey,
    );
    if (target < 0) return;
    _flushListenTelemetry(PlaybackEndReason.replaced);
    _autoSkipCount = 0;
    await _loadAndPlayAtIndex(target);
  }

  Future<void> _loadAndPlayAtIndex(
    int index, {
    bool automatic = false,
    PlaybackSource? source,
  }) async {
    final q = queueNotifier.value;
    if (index < 0 || index >= q.length) return;

    _telemetryFlushedForCurrentSong = false;
    _sourceReadyForTelemetry = false;
    _listeningTime
      ..stop()
      ..reset();
    final generation = ++_loadGeneration;
    isResolvingNotifier.value = false;
    _currentIndex = index;
    var song = q[index];
    _automatic = automatic;
    _playbackSource =
        (song.songKey.startsWith('essential_classics::') ||
            song.songKey.startsWith('gdrive::'))
        ? PlaybackSource.peaceful
        : source ?? _queueSource;
    _manualReplay =
        !automatic && currentSongNotifier.value?.songKey == song.songKey;
    currentSongNotifier.value = song;
    refreshAdaptiveQueue();
    errorNotifier.value = null;
    mediaItem.add(_toMediaItem(song));
    _broadcastPlaybackState();

    try {
      final localPath = song.localAudioPath;
      if (localPath != null &&
          localPath.isNotEmpty &&
          File(localPath).existsSync()) {
        await _player.setAudioSource(AudioSource.file(localPath));
      } else {
        var streamUrl = song.streamUrl;
        final isPeacefulOrDrive =
            song.songKey.startsWith('essential_classics::') ||
            song.songKey.startsWith('gdrive::');
        final hasDriveStream = (streamUrl ?? '').contains(
          'googleapis.com/drive/v3/files/',
        );
        final needs320Upgrade =
            !hasDriveStream &&
            !isPeacefulOrDrive &&
            qualityNotifier.value == AudioQuality.high &&
            JioSaavnService.isLowerBitrateStreamUrl(streamUrl);

        if (!hasDriveStream &&
            (streamUrl == null ||
                streamUrl.isEmpty ||
                needs320Upgrade ||
                (!isPeacefulOrDrive &&
                    qualityNotifier.value != AudioQuality.high))) {
          isResolvingNotifier.value = true;
          if (isPeacefulOrDrive) {
            final driveUrl = await GoogleDriveAudioService.instance
                .resolveStreamUrlForSong(song);
            if (generation != _loadGeneration) return;
            if (driveUrl != null && driveUrl.isNotEmpty) {
              streamUrl = driveUrl;
              song = song.copyWith(streamUrl: streamUrl);
              _updateSongInQueue(song);
              await db.updateStreamAndImage(
                song.songKey,
                streamUrl: song.streamUrl,
                imageUrl: song.imageUrl,
              );
            }
          }

          if (streamUrl == null || streamUrl.isEmpty) {
            final track = await jiosaavn.resolveTrackForSong(song);
            if (generation != _loadGeneration) return;
            final resolvedUrl = track?.bestUrlForQuality(qualityNotifier.value);
            if (resolvedUrl != null && resolvedUrl.isNotEmpty) {
              streamUrl = resolvedUrl;
              final resolvedImage =
                  (song.imageUrl == null || song.imageUrl!.isEmpty)
                  ? track?.imageUrl
                  : song.imageUrl;
              song = song.copyWith(
                streamUrl: streamUrl,
                imageUrl: resolvedImage,
              );
              _updateSongInQueue(song);
              await db.updateStreamAndImage(
                song.songKey,
                streamUrl: song.streamUrl,
                imageUrl: song.imageUrl,
              );
            }
          }
          isResolvingNotifier.value = false;
        }

        if (streamUrl == null || streamUrl.isEmpty) {
          throw StateError('No playable stream found for ${song.title}');
        }

        if (generation != _loadGeneration) return;
        final sourceTimeout =
            streamUrl.contains('googleapis.com/drive/v3/files/')
            ? const Duration(seconds: 30)
            : const Duration(seconds: 15);
        await _player
            .setAudioSource(AudioSource.uri(Uri.parse(streamUrl)))
            .timeout(sourceTimeout);
        await dsp.syncAfterPlaybackStart();
      }

      if (localPath != null &&
          localPath.isNotEmpty &&
          File(localPath).existsSync()) {
        await dsp.syncAfterPlaybackStart();
      }

      if (generation != _loadGeneration) return;
      _autoSkipCount = 0;
      _sessionPlayCounts[song.songKey] =
          (_sessionPlayCounts[song.songKey] ?? 0) + 1;
      song = song.copyWith(
        playCount: song.playCount + 1,
        lastPlayedAt: DateTime.now().millisecondsSinceEpoch,
      );
      _updateSongInQueue(song);
      mediaItem.add(_toMediaItem(song, duration: _player.duration));
      await db.recordPlay(song.songKey);
      historyRevision.value++;
      if (generation != _loadGeneration) return;
      _sourceReadyForTelemetry = true;
      if (_player.playing && _player.processingState == ProcessingState.ready) {
        _listeningTime.start();
      }
      await _player.play();
      if (generation == _loadGeneration) _preResolveUpcoming();
    } catch (e) {
      if (generation != _loadGeneration) return;
      isResolvingNotifier.value = false;
      _autoSkipCount += 1;
      _flushListenTelemetry(PlaybackEndReason.error);
      final active = queueNotifier.value;
      if (_autoSkipCount <= _maxAutoSkipFailures && active.length > 1) {
        final nextIndex = (_currentIndex + 1) % active.length;
        await _loadAndPlayAtIndex(nextIndex, automatic: true);
      } else {
        errorNotifier.value = 'Playback failed: $e';
        _broadcastPlaybackState();
      }
    }
  }

  void _preResolveUpcoming() {
    final q = queueNotifier.value;
    if (q.length <= 1) return;

    for (var offset = 1; offset <= 2; offset++) {
      final idx = (_currentIndex + offset) % q.length;
      if (idx == _currentIndex) continue;
      final candidate = q[idx];
      if ((candidate.streamUrl != null && candidate.streamUrl!.isNotEmpty) &&
          (candidate.imageUrl != null && candidate.imageUrl!.isNotEmpty)) {
        continue;
      }
      if (_preResolvingKeys.contains(candidate.songKey)) continue;

      _preResolvingKeys.add(candidate.songKey);
      final isPeacefulOrDrive =
          candidate.songKey.startsWith('essential_classics::') ||
          candidate.songKey.startsWith('gdrive::');
      unawaited(
        Future<void>(() async {
              if (isPeacefulOrDrive) {
                final driveUrl = await GoogleDriveAudioService.instance
                    .resolveStreamUrlForSong(candidate);
                if (driveUrl != null && driveUrl.isNotEmpty) {
                  final updated = candidate.copyWith(streamUrl: driveUrl);
                  _updateSongInQueue(updated);
                  await db.updateStreamAndImage(
                    updated.songKey,
                    streamUrl: updated.streamUrl,
                    imageUrl: updated.imageUrl,
                  );
                  return;
                }
              }
              final track = await jiosaavn.resolveTrackForSong(candidate);
              if (track == null) return;
              final url = track.bestUrlForQuality(qualityNotifier.value);
              final image =
                  (candidate.imageUrl == null || candidate.imageUrl!.isEmpty)
                  ? track.imageUrl
                  : candidate.imageUrl;
              if ((url != null && url.isNotEmpty) ||
                  (image != null && image.isNotEmpty)) {
                final updated = candidate.copyWith(
                  streamUrl:
                      (candidate.streamUrl == null ||
                          candidate.streamUrl!.isEmpty)
                      ? url
                      : candidate.streamUrl,
                  imageUrl: image,
                );
                _updateSongInQueue(updated);
                await db.updateStreamAndImage(
                  updated.songKey,
                  streamUrl: updated.streamUrl,
                  imageUrl: updated.imageUrl,
                );
              }
            })
              .catchError((_) {
              // Log background pre-resolution failures in debug mode
              assert(() {
                debugPrint('Pre-resolution failed for ${candidate.songKey}: $_');
                return true;
              }());
            })
            .whenComplete(() {
              _preResolvingKeys.remove(candidate.songKey);
            }),
      );
    }
  }

  void _setQueue(List<Song> songs) {
    queueNotifier.value = List<Song>.unmodifiable(songs);
    queue.add(songs.map(_toMediaItem).toList());
  }

  void updateSongInQueue(Song updated) => _updateSongInQueue(updated);

  void _updateSongInQueue(Song updated) {
    final q = List<Song>.from(queueNotifier.value);
    final idx = q.indexWhere((s) => s.songKey == updated.songKey);
    if (idx >= 0) {
      q[idx] = updated;
      _setQueue(q);
    }
    if (currentSongNotifier.value?.songKey == updated.songKey) {
      currentSongNotifier.value = updated;
      mediaItem.add(_toMediaItem(updated, duration: _player.duration));
    }
    final origIdx = _originalQueue.indexWhere(
      (s) => s.songKey == updated.songKey,
    );
    if (origIdx >= 0) {
      final origCopy = List<Song>.from(_originalQueue);
      origCopy[origIdx] = updated;
      _originalQueue = List<Song>.unmodifiable(origCopy);
    }
  }

  MediaItem _toMediaItem(Song song, {Duration? duration}) {
    final art = song.imageUrl;
    return MediaItem(
      id: song.songKey,
      title: song.title,
      artist: song.artist,
      album: song.category,
      genre: song.genre.isNotEmpty ? song.genre : song.category,
      displayTitle: song.title,
      displaySubtitle: '${song.artist} • ${song.category}',
      duration: duration,
      artUri: (art != null && art.isNotEmpty) ? Uri.tryParse(art) : null,
    );
  }

  void _broadcastPlaybackState() {
    final playing = _player.playing;
    playbackState.add(
      PlaybackState(
        controls: <MediaControl>[
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const <MediaAction>{
          MediaAction.play,
          MediaAction.pause,
          MediaAction.playPause,
          MediaAction.stop,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const <int>[0, 1, 2],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _currentIndex >= 0 ? _currentIndex : null,
      ),
    );
  }

  Future<void> dispose() async {
    await _playbackEventSub.cancel();
    await _playerStateSub.cancel();
    await _durationSub.cancel();
    await _player.dispose();
    currentSongNotifier.dispose();
    queueNotifier.dispose();
    isShuffleNotifier.dispose();
    isAutoplayNotifier.dispose();
    qualityNotifier.dispose();
    isResolvingNotifier.dispose();
    errorNotifier.dispose();
    historyRevision.dispose();
  }
}
