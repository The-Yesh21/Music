import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/database_helper.dart';
import '../models/song.dart';
import '../models/song_identity.dart';
import '../recommendation/audio/audio_analysis_queue.dart';
import '../recommendation/audio/sqlite_audio_feature_provider.dart';
import '../recommendation/models/recommendation_models.dart';
import '../recommendation/recommendation_engine.dart';
import '../services/audio_player_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/jiosaavn_service.dart';
import '../services/offline_download_service.dart';
import '../services/sleep_timer_service.dart';
import '../services/taste_engine.dart';
import '../services/youtube_playlist_service.dart';
import '../theme/spotify_theme.dart';

String audioQualityLabel(AudioQuality quality) {
  final name = quality.name.toLowerCase();
  if (name.contains('320') || name.contains('high')) return '320 kbps';
  if (name.contains('160') || name.contains('med')) return '160 kbps';
  if (name.contains('96') || name.contains('low')) return '96 kbps';
  return quality.name;
}

class AppController extends ChangeNotifier {
  AppController({
    required this.db,
    required this.audioHandler,
    SleepTimerService? sleepTimer,
    SqliteAudioFeatureProvider? audioFeatureProvider,
    RecommendationEngine? recommendationEngine,
    bool initialDarkMode = true,
  }) : audioFeatureProvider =
           audioFeatureProvider ?? SqliteAudioFeatureProvider(db: db),
       sleepTimer =
           sleepTimer ??
           SleepTimerService(
             isPlaying: () => audioHandler.isPlaying,
             playingStream: audioHandler.playingStream,
             onFadeOutAndPause:
                 ({
                   required Duration duration,
                   required bool Function() shouldCancel,
                 }) => audioHandler.fadeOutAndPause(
                   duration: duration,
                   shouldCancel: shouldCancel,
                 ),
             onCancelFadeOut: audioHandler.cancelFadeOut,
           ) {
    this.recommendationEngine =
        recommendationEngine ??
        RecommendationEngine(
          db: db,
          audioFeatureProvider: this.audioFeatureProvider,
        );
    audioAnalysisQueue = AudioAnalysisQueue(
      db: db,
      featureProvider: this.audioFeatureProvider,
      recommendationEngine: this.recommendationEngine,
    );
    _isDarkMode = initialDarkMode;
    themeNotifier.value = initialDarkMode;
  }

  final DatabaseHelper db;
  final EchoTubeAudioHandler audioHandler;
  final SleepTimerService sleepTimer;
  final SqliteAudioFeatureProvider audioFeatureProvider;
  late final RecommendationEngine recommendationEngine;
  late final AudioAnalysisQueue audioAnalysisQueue;

  List<Song> _songs = const [];
  List<ListeningContextEvent> _contextEvents = const [];
  bool excludePeacefulFromTaste = false;
  static const _peacefulTastePref = 'exclude_peaceful_from_taste';

  List<ListeningContextEvent> get _tasteEvents => excludePeacefulFromTaste
      ? _contextEvents.where((event) => !event.isPeaceful).toList()
      : _contextEvents;

  static bool _isPeacefulSong(Song song) =>
      song.songKey.startsWith('essential_classics::') ||
      song.songKey.startsWith('gdrive::');

  List<Song> get _tasteLibrary => excludePeacefulFromTaste
      ? _songs.where((song) => !_isPeacefulSong(song)).toList()
      : _songs;

  Future<void> setExcludePeacefulFromTaste(bool exclude) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_peacefulTastePref, exclude);
    excludePeacefulFromTaste = exclude;
    _sessionWalkInStack = const [];
    _recomputeRecommendations();
    audioHandler.refreshAdaptiveQueue();
    notifyListeners();
    unawaited(refreshDiscovery());
  }

  List<Song> _rankUpcoming(List<Song> candidates, Song? current) {
    final events = _tasteEvents;
    final latest = audioHandler.latestListeningEvent;
    final includeLatest =
        latest != null &&
        (!excludePeacefulFromTaste || !latest.isPeaceful) &&
        !events.any(
          (event) =>
              event.songKey == latest.songKey &&
              event.playedAt == latest.playedAt,
        );
    final effectiveCurrent =
        excludePeacefulFromTaste &&
                current != null &&
                _isPeacefulSong(current)
            ? null
            : current;
    final combinedEvents = [if (includeLatest) latest, ...events];
    final ranked = recommendationEngine.rankCandidatesSync(
      candidates: candidates,
      dayPhase: currentDayPhase.name,
      currentSongKey: effectiveCurrent?.songKey,
      events: combinedEvents,
      limit: candidates.length,
    );
    if (ranked.isNotEmpty) {
      return ranked.map((r) => r.song).toList();
    }
    return TasteEngine.instance.rankUpNext(
      candidates,
      library: _tasteLibrary,
      currentSong: effectiveCurrent,
      events: combinedEvents,
    );
  }

  bool _isLoading = true;
  bool startupFailed = false;
  bool needsArtistSetup = false;
  List<String> favoriteArtists = const [];
  List<String> favoriteMoods = const [];

  Future<void> saveFavoriteArtists(
    List<String> artists,
    List<String> moods,
  ) async {
    final completingSetup = needsArtistSetup;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('favorite_artists_v1', artists);
    await prefs.setStringList('favorite_moods_v2', moods);
    favoriteArtists = List.unmodifiable(artists);
    favoriteMoods = List.unmodifiable(moods);
    _sessionWalkInStack = const [];
    _recomputeRecommendations();
    if (completingSetup) {
      final hasChoices = artists.isNotEmpty || moods.isNotEmpty;
      await prefs.setBool('taste_onboarding_v2', true);
      needsArtistSetup = false;
      notifyListeners();
      if (hasChoices) unawaited(_playOnboardingChoices());
    }
    notifyListeners();
    unawaited(refreshDiscovery());
  }

  Future<void> _playOnboardingChoices() async {
    final current = audioHandler.currentSongNotifier.value;
    final queue = await _onboardingQueue();
    if (audioHandler.currentSongNotifier.value?.songKey != current?.songKey) {
      return;
    }
    if (queue.isEmpty) {
      audioHandler.errorNotifier.value =
          'No matching music is available yet. Try Search when connected.';
      return;
    }
    await audioHandler.playQueue(queue, source: PlaybackSource.recommendation);
  }

  Future<List<Song>> _onboardingQueue() async {
    final matching = _recommendedLibrary
        .map((r) => r.song)
        .where(
          (song) =>
              (favoriteArtists.isEmpty ||
              song.artist
                  .split(',')
                  .any(
                    (artist) => favoriteArtists.any(
                      (name) =>
                          name.toLowerCase() == artist.trim().toLowerCase(),
                    ),
                  )),
        )
        .toList();
    if (favoriteArtists.isEmpty) {
      return matching
          .where(
            (song) =>
                favoriteMoods.isEmpty || favoriteMoods.contains(song.category),
          )
          .toList();
    }
    final seen = matching.map((song) => song.songKey).toSet();
    final category = favoriteMoods.firstOrNull ?? 'Happy';
    final discovered = await Future.wait(
      favoriteArtists.take(5).map((artist) async {
        try {
          final tracks = await JioSaavnService.instance
              .searchSongs(artist, limit: 8)
              .timeout(const Duration(seconds: 12));
          return tracks
              .where(
                (track) =>
                    track.downloadUrls.isNotEmpty &&
                    track.artist.toLowerCase().contains(artist.toLowerCase()),
              )
              .take(3)
              .map(
                (track) => track.toSong(
                  category,
                  quality: audioHandler.qualityNotifier.value,
                ),
              )
              .toList();
        } catch (_) {
          return <Song>[];
        }
      }),
    );
    matching.sort(
      (a, b) => (favoriteMoods.contains(b.category) ? 1 : 0).compareTo(
        favoriteMoods.contains(a.category) ? 1 : 0,
      ),
    );
    return [
      ...matching,
      for (final group in discovered)
        for (final song in group)
          if (seen.add(song.songKey)) song,
    ];
  }

  bool _isSyncing = false;
  bool _isBatterySaver = false;
  bool _isDarkMode = true;
  static const String darkModePreferenceKey = 'echotube_dark_mode';
  final ValueNotifier<bool> themeNotifier = ValueNotifier<bool>(true);
  final Map<String, double> _downloadProgress = {};
  List<String> _topArtists = const [];
  List<String> _topGenres = const [];
  List<RecommendedSong> _recommendedLibrary = const [];
  List<DiscoveryShelf> _discoveryShelves = const [];
  List<RecommendedSong> _timeOfDayRecommendations = const [];
  List<DiscoveredRecommendation> _discoveredRecommendations = const [];
  List<EmotionCollection> _emotionCollections = const [];
  List<Song> _sessionWalkInStack = const [];
  final Random _random = Random();
  bool _isDiscovering = false;
  bool _refreshDiscoveryAgain = false;

  List<Song> get songs => _songs;
  bool get isLoading => _isLoading;
  bool get isSyncing => _isSyncing;
  bool get isBatterySaver => _isBatterySaver;
  bool get isDarkMode => _isDarkMode;
  Map<String, double> get downloadProgress =>
      Map.unmodifiable(_downloadProgress);
  List<String> get topArtists => _topArtists;
  List<String> get topGenres => _topGenres;
  List<RecommendedSong> get recommendedLibrary => _recommendedLibrary;
  List<DiscoveryShelf> get discoveryShelves => _discoveryShelves;
  List<RecommendedSong> get timeOfDayRecommendations =>
      _timeOfDayRecommendations;
  DayPhase get currentDayPhase => TasteEngine.instance.currentDayPhase();
  List<DiscoveredRecommendation> get discoveredRecommendations =>
      _discoveredRecommendations;
  List<EmotionCollection> get emotionCollections => _emotionCollections;
  bool get isDiscovering => _isDiscovering;

  SongInsight insightFor(Song song) =>
      TasteEngine.instance.analyzeSongInsight(song);

  SongFrequencyStatus frequencyStatusFor(Song song) => TasteEngine.instance
      .frequencyStatusFor(song, contextEvents: _contextEvents);

  List<Song> get likedSongs =>
      _songs.where((s) => !s.isRemoved && s.isLiked).toList();

  List<Song> get downloadedSongs =>
      _songs.where((s) => !s.isRemoved && s.isDownloaded).toList();

  List<Song> get newlyAddedSongs {
    final added =
        _songs.where((s) => !s.isRemoved && (s.isCustom || s.isNew)).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return added.take(20).toList();
  }

  /// Builds a fresh 18-song stack per session mixing newly added, unplayed,
  /// liked, and catalog tracks so every app launch starts with new songs.
  List<Song> get walkInStackSongs {
    if (_sessionWalkInStack.isNotEmpty) return _sessionWalkInStack;
    return _buildFreshSessionStack();
  }

  List<Song> _buildFreshSessionStack() {
    final seen = <String>{};
    final stack = <Song>[];

    void addShuffled(
      List<Song> source,
      int maxTake, {
      bool allowCapped = false,
    }) {
      final copy = List<Song>.from(source)..shuffle(_random);
      // Prefer lower-frequency tracks (<= 2 plays) so overplayed tracks cool down.
      copy.sort(
        (a, b) => (a.playCount > 2 ? 1 : 0).compareTo(b.playCount > 2 ? 1 : 0),
      );
      var taken = 0;
      for (final s in copy) {
        if (stack.length >= 18 || taken >= maxTake) return;
        if (excludePeacefulFromTaste && _isPeacefulSong(s)) continue;
        if (s.earlySkipCount >= 2 ||
            (s.earlySkipCount > s.fullPlayCount && !s.isLiked)) {
          continue;
        }
        if (!allowCapped && frequencyStatusFor(s).isCapped) {
          continue;
        }
        if (audioHandler.sessionPlaysFor(s.songKey) >=
            TasteEngine.maxRepeatsPerWindow) {
          continue;
        }
        if (!s.isRemoved && seen.add(s.songKey)) {
          stack.add(s);
          taken += 1;
        }
      }
    }

    final unplayed = _songs
        .where((s) => !s.isRemoved && s.playCount == 0)
        .toList();
    final timePicks = _timeOfDayRecommendations.map((r) => r.song).toList();
    addShuffled(_recommendedLibrary.map((item) => item.song).toList(), 15);
    addShuffled(timePicks, 3);
    addShuffled(newlyAddedSongs, 5);
    addShuffled(unplayed, 5);
    addShuffled(likedSongs, 4);
    addShuffled(_songs, 18);
    if (stack.length < 6) {
      addShuffled(_songs, 18, allowCapped: true);
    }
    stack.shuffle(_random);
    _sessionWalkInStack = stack;
    return stack;
  }

  List<Song> get recentlyPlayed {
    final played =
        _songs.where((s) => !s.isRemoved && s.lastPlayedAt != null).toList()
          ..sort((a, b) => b.lastPlayedAt!.compareTo(a.lastPlayedAt!));
    return played.take(12).toList();
  }

  List<Song> get mostPlayed {
    final played = _songs.where((s) => !s.isRemoved && s.playCount > 0).toList()
      ..sort((a, b) => b.playCount.compareTo(a.playCount));
    return played.take(15).toList();
  }

  List<Song> songsForCategory(String cat) {
    final normalized = cat.trim().toLowerCase();
    return _songs
        .where(
          (s) => !s.isRemoved && s.category.trim().toLowerCase() == normalized,
        )
        .toList();
  }

  Future<void> init({SharedPreferences? existingPreferences}) async {
    _isLoading = true;
    startupFailed = false;
    notifyListeners();

    try {
      const waitLimit = Duration(seconds: 10);
      final prefs =
          existingPreferences ??
          await SharedPreferences.getInstance().timeout(waitLimit);
      excludePeacefulFromTaste = prefs.getBool(_peacefulTastePref) ?? false;
      favoriteArtists = prefs.getStringList('favorite_artists_v1') ?? const [];
      favoriteMoods = prefs.getStringList('favorite_moods_v2') ?? const [];
      needsArtistSetup = prefs.getBool('taste_onboarding_v2') != true;
      _isDarkMode = prefs.getBool(darkModePreferenceKey) ?? _isDarkMode;
      SpotifyColors.setDarkMode(_isDarkMode);
      themeNotifier.value = _isDarkMode;

      await _reloadFromDb(timeout: waitLimit);
      if (_songs.isEmpty) {
        final rawJson = await rootBundle.loadString(
          'assets/categorized_songs.json',
        );
        await db.seedFromAssetJson(rawJson).timeout(waitLimit);
        await _reloadFromDb(timeout: waitLimit);
      }
    } catch (error) {
      startupFailed = true;
      debugPrint('Unable to open the EchoTube library: $error');
      return;
    } finally {
      _isLoading = false;
      notifyListeners();
    }

    audioHandler.currentSongNotifier.addListener(_onCurrentSongChanged);
    audioHandler.historyRevision.addListener(_onHistoryChanged);
    audioHandler.recommendedQueue = () =>
        _recommendedLibrary.map((r) => r.song).toList();
    audioHandler.rankUpcoming = _rankUpcoming;
    audioHandler.onRecordListenOutcome =
        (
          ListeningContextEvent event, {
          required bool isEarlySkip,
          required bool isFullPlay,
        }) => recommendationEngine.recordPlaybackEvent(
          event,
          listenedMs: event.listenedMs,
          updateSongAggregates: true,
          isEarlySkip: isEarlySkip,
          isFullPlay: isFullPlay,
        );
    audioHandler.onAutoplayRefillNeeded =
        (remaining, lastKey, currentKeys) async {
          final more = await recommendationEngine.refillAutoplayQueueIfNeeded(
            autoplayEnabled: audioHandler.isAutoplayNotifier.value,
            remainingQueueLength: remaining,
            lastQueuedKey: lastKey,
            dayPhase: currentDayPhase.name,
            currentQueueKeys: currentKeys,
            songsOverride: _tasteLibrary,
            eventsOverride: _tasteEvents,
          );
          return more.map((c) => c.song).toList();
        };
    unawaited(sleepTimer.init());
    unawaited(
      audioFeatureProvider.refreshFromDb().then((_) {
        recommendationEngine.invalidateCatalogCache();
        unawaited(audioAnalysisQueue.start());
      }).catchError((_) {}),
    );
    if (!needsArtistSetup) unawaited(refreshDiscovery());
    unawaited(syncNow());
  }

  void _onCurrentSongChanged() {
    _recomputeRecommendations();
    notifyListeners();
  }

  Future<void> _onHistoryChanged() async {
    await _reloadFromDb();
    notifyListeners();
  }

  void _recomputeRecommendations() {
    final currentSong = audioHandler.currentSongNotifier.value;
    final library = _tasteLibrary;
    final events = _tasteEvents;
    final profile = TasteEngine.instance.buildProfile(
      library,
      favoriteArtists: favoriteArtists,
      favoriteMoods: favoriteMoods,
      contextEvents: events,
    );
    _topArtists = profile.topArtists;
    _topGenres = profile.topGenres;
    final hybrid = recommendationEngine.rankCandidatesSync(
      candidates: library,
      currentSongKey: currentSong?.songKey,
      dayPhase: currentDayPhase.name,
      events: events,
      limit: 15,
    );
    if (hybrid.isNotEmpty) {
      _recommendedLibrary = hybrid
          .map(
            (item) => RecommendedSong(
              song: item.song,
              score: item.finalScore,
              reason: _reasonFromBreakdown(item.scoreBreakdown),
            ),
          )
          .toList();
    } else {
      _recommendedLibrary = TasteEngine.instance.recommendFromLibrary(
        library.where((song) => song.songKey != currentSong?.songKey).toList(),
        tasteProfile: profile,
        contextEvents: events,
        limit: 15,
      );
    }
    _discoveryShelves = recommendationEngine.buildDiscoveryShelvesSync(
      songs: library,
      events: events,
      dayPhase: currentDayPhase.name,
    );
    _timeOfDayRecommendations = TasteEngine.instance.recommendForTimeOfDay(
      library,
      contextEvents: events,
      limit: 15,
    );
    _emotionCollections = TasteEngine.instance.segregateByEmotion(_songs);
    if (_sessionWalkInStack.isEmpty && _songs.isNotEmpty) {
      _buildFreshSessionStack();
    }
  }

  String _reasonFromBreakdown(Map<String, double> breakdown) {
    final transition = breakdown['transitionScore'] ?? 0.0;
    final sessionSim = breakdown['sessionSim'] ?? 0.0;
    final phase = breakdown['dayPhaseScore'] ?? 0.0;
    final ucb = breakdown['ucbBonus'] ?? 0.0;
    if (transition >= 0.35) return 'Flows well from what you just played';
    if (sessionSim >= 0.72) return 'Matches your current session vibe';
    if (phase >= 0.70) return 'Great fit for ${currentDayPhase.name}';
    if (ucb >= 0.75) return 'Fresh pick to rediscover';
    return 'Tailored to your taste profile';
  }

  Future<void> refreshDiscovery() async {
    if (_songs.isEmpty) return;
    if (_isDiscovering) {
      _refreshDiscoveryAgain = true;
      return;
    }
    _isDiscovering = true;
    notifyListeners();
    try {
      final all = await db.getAllSongs(includeRemoved: true);
      final results = await TasteEngine.instance.discoverNewSongs(
        allExistingSongs: excludePeacefulFromTaste
            ? all
                  .map(
                    (song) => _isPeacefulSong(song)
                        ? song.copyWith(isRemoved: true)
                        : song,
                  )
                  .toList()
            : all,
        favoriteArtists: favoriteArtists,
        favoriteMoods: favoriteMoods,
        contextEvents: _tasteEvents,
        limit: 15,
      );
      _discoveredRecommendations = results.where((item) {
        final candidate = SongIdentity(
          item.track.toSong(item.suggestedCategory),
        );
        return !_removedDiscoveries.any(candidate.matches);
      }).toList();
    } catch (_) {
      // Keep previous recommendations if offline.
    } finally {
      _isDiscovering = false;
      notifyListeners();
      if (_refreshDiscoveryAgain) {
        _refreshDiscoveryAgain = false;
        unawaited(refreshDiscovery());
      }
    }
  }

  Future<void> _reloadFromDb({Duration? timeout}) async {
    final songs = db.getAllSongs();
    _songs = timeout == null ? await songs : await songs.timeout(timeout);
    final history = db.getRecentContextEvents();
    _contextEvents = timeout == null
        ? await history
        : await history.timeout(timeout);
    _recomputeRecommendations();
  }

  Future<void> syncNow() async {
    if (_isSyncing) return;
    _isSyncing = true;
    notifyListeners();
    try {
      await CloudSyncService.instance.syncWithDatabase(db);
      recommendationEngine.invalidateCatalogCache();
      await _reloadFromDb();
    } catch (_) {
      // Keep local library usable when offline or sync fails.
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    PlaybackSource source = PlaybackSource.library,
  }) async {
    final targetQueue = (queue != null && queue.isNotEmpty)
        ? queue
        : <Song>[song];
    await db.insertSongIfMissing(song);
    await audioHandler.playSong(
      song,
      contextQueue: targetQueue,
      source: source,
    );
  }

  Future<void> playCategory(String category, {bool shuffle = false}) async {
    final list = List<Song>.from(songsForCategory(category));
    if (list.isEmpty) return;
    await audioHandler.playQueue(list, shuffle: shuffle);
    await _reloadFromDb();
    notifyListeners();
  }

  Future<void> playLiked({bool shuffle = false}) async {
    final list = List<Song>.from(likedSongs);
    if (list.isEmpty) return;
    await audioHandler.playQueue(list, shuffle: shuffle);
    await _reloadFromDb();
    notifyListeners();
  }

  Future<void> playDownloaded({bool shuffle = false}) async {
    final list = List<Song>.from(downloadedSongs);
    if (list.isEmpty) return;
    await audioHandler.playQueue(list, shuffle: shuffle);
    await _reloadFromDb();
    notifyListeners();
  }

  Future<void> playSongsList(
    List<Song> list, {
    bool shuffle = false,
    PlaybackSource source = PlaybackSource.library,
  }) async {
    final copy = List<Song>.from(list);
    if (copy.isEmpty) return;
    await audioHandler.playQueue(copy, shuffle: shuffle, source: source);
    await _reloadFromDb();
    notifyListeners();
  }

  Future<void> toggleLike(Song song) async {
    final stored =
        _songs.where((s) => s.songKey == song.songKey).firstOrNull ?? song;
    final newLiked = !stored.isLiked;
    await db.insertSongIfMissing(stored);
    await db.toggleLike(song.songKey, newLiked);
    await _reloadFromDb();
    if (audioHandler.currentSongNotifier.value?.songKey == song.songKey) {
      audioHandler.currentSongNotifier.value = audioHandler
          .currentSongNotifier
          .value!
          .copyWith(isLiked: newLiked);
    }
    notifyListeners();
    unawaited(refreshDiscovery());
  }

  final _removedDiscoveries = <SongIdentity>[];

  /// Explicit "Not Feeling This" live pivot: logs negative feedback, pushes
  /// the skipped vibe away via Rocchio, replaces upcoming queue tail, and
  /// advances immediately to the next track.
  Future<void> handleNotFeelingThis(Song song) async {
    final regenerated = await recommendationEngine.handleNotFeelingThis(
      song.songKey,
      dayPhase: currentDayPhase.name,
      limit: 15,
      songsOverride: _tasteLibrary,
      eventsOverride: _tasteEvents,
    );
    final nextSongs = regenerated.map((c) => c.song).toList();
    if (nextSongs.isNotEmpty) {
      audioHandler.replaceUpcomingQueue(nextSongs);
      await audioHandler.skipToNext(fromAutoplay: false);
    } else {
      await audioHandler.skipToNext(fromAutoplay: false);
    }
    await _reloadFromDb();
    notifyListeners();
  }

  Future<void> removeSong(Song song) async {
    await db.setRecordingRemoved(song, true);
    recommendationEngine.invalidateCatalogCache();
    final target = SongIdentity(song);
    _removedDiscoveries.add(target);
    _discoveredRecommendations = _discoveredRecommendations
        .where(
          (item) => !target.matches(
            SongIdentity(item.track.toSong(item.suggestedCategory)),
          ),
        )
        .toList();
    await _reloadFromDb();
    notifyListeners();
    unawaited(audioHandler.removeRecordingFromQueue(target));
  }

  Future<void> restoreSong(Song song) async {
    await db.setRecordingRemoved(song, false);
    recommendationEngine.invalidateCatalogCache();
    _removedDiscoveries.removeWhere(SongIdentity(song).matches);
    await _reloadFromDb();
    notifyListeners();
    unawaited(refreshDiscovery());
  }

  Song? findLibrarySongForTrack(JioSaavnTrack track) {
    final target = SongIdentity(track.toSong('Happy'));
    return _songs
        .where((song) => target.matches(SongIdentity(song)))
        .firstOrNull;
  }

  String _inferCategoryForTrack(JioSaavnTrack track) {
    final primaryArtist = track.artist.split(',').first.trim().toLowerCase();
    if (primaryArtist.isNotEmpty && primaryArtist != 'unknown artist') {
      final match = _songs
          .where(
            (s) =>
                !s.isRemoved && s.artist.toLowerCase().contains(primaryArtist),
          )
          .firstOrNull;
      if (match != null) return match.category;
    }
    final temp = track.toSong('Happy');
    final emotion = TasteEngine.instance.classifyEmotion(temp);
    switch (emotion) {
      case EmotionCluster.heartbreak:
      case EmotionCluster.chill:
        return 'Lonely';
      case EmotionCluster.euphoria:
        return 'Enjoyment';
      case EmotionCluster.warmth:
      case EmotionCluster.sunshine:
        return 'Happy';
    }
  }

  /// Builds a list of similar tracks from the existing library/playlist to
  /// queue immediately after playing a searched [seed].
  List<Song> buildSimilarLibraryQueue(Song seed, {int limit = 20}) {
    final ranked = TasteEngine.instance.recommendFromLibrary(
      _tasteLibrary,
      currentSong: seed,
      contextEvents: _tasteEvents,
      limit: limit,
    );
    final result = <Song>[for (final rec in ranked) rec.song];
    final seenKeys = <String>{seed.songKey, ...result.map((s) => s.songKey)};

    if (result.length < limit) {
      final seedEmotion = TasteEngine.instance.classifyEmotion(seed);
      for (final s in _tasteLibrary) {
        if (result.length >= limit) break;
        if (s.isRemoved || seenKeys.contains(s.songKey)) continue;
        if (s.earlySkipCount >= 2 || frequencyStatusFor(s).isCapped) continue;
        final sameCategory =
            s.category.toLowerCase() == seed.category.toLowerCase();
        final sameEmotion =
            TasteEngine.instance.classifyEmotion(s) == seedEmotion;
        if (sameCategory || sameEmotion) {
          seenKeys.add(s.songKey);
          result.add(s);
        }
      }
    }
    return result;
  }

  /// Plays a track from Search and queues similar tracks from the existing
  /// playlists right behind it. Returns how many similar songs were queued.
  Future<int> playSearchTrack(JioSaavnTrack track) async {
    final quality = audioHandler.qualityNotifier.value;
    final existing = findLibrarySongForTrack(track);
    final categoryHint = existing?.category ?? _inferCategoryForTrack(track);
    final streamUrl = track.bestUrlForQuality(quality);

    Song seed;
    if (existing != null) {
      seed = existing.copyWith(
        streamUrl: streamUrl ?? existing.streamUrl,
        imageUrl: (track.imageUrl != null && track.imageUrl!.isNotEmpty)
            ? track.imageUrl
            : existing.imageUrl,
        apiId: track.id.isNotEmpty ? track.id : existing.apiId,
      );
    } else {
      final raw = track.toSong(categoryHint, quality: quality);
      final emotionLabel = TasteEngine.instance.classifyEmotion(raw).label;
      seed = raw.copyWith(
        mood: raw.mood.isNotEmpty ? raw.mood : emotionLabel,
        genre: raw.genre.isNotEmpty ? raw.genre : 'Pop',
      );
    }

    final similar = buildSimilarLibraryQueue(seed, limit: 20);
    await audioHandler.playQueue(
      <Song>[seed, ...similar],
      startIndex: 0,
      shuffle: false,
      source: PlaybackSource.search,
    );
    return similar.length;
  }

  Future<Song> addSearchTrackToCategory(
    JioSaavnTrack track,
    String category,
  ) async {
    final quality = audioHandler.qualityNotifier.value;
    final base = track.toSong(category, quality: quality);
    final target = SongIdentity(base);
    final existing =
        findLibrarySongForTrack(track) ??
        (await db.getAllSongs(includeRemoved: true))
            .where((song) => target.matches(SongIdentity(song)))
            .firstOrNull;
    final emotionLabel = TasteEngine.instance.classifyEmotion(base).label;

    final song = (existing ?? base).copyWith(
      category: category,
      mood: (existing != null && existing.mood.isNotEmpty)
          ? existing.mood
          : emotionLabel,
      genre: (existing != null && existing.genre.isNotEmpty)
          ? existing.genre
          : (track.language.isNotEmpty ? track.language : category),
      streamUrl: track.bestUrlForQuality(quality) ?? existing?.streamUrl,
      imageUrl: (track.imageUrl != null && track.imageUrl!.isNotEmpty)
          ? track.imageUrl
          : existing?.imageUrl,
      apiId: track.id.isNotEmpty ? track.id : existing?.apiId,
      isCustom: true,
      isNew: true,
      isRemoved: false,
      pendingSync: true,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await db.setRecordingRemoved(song, false);
    _removedDiscoveries.removeWhere(SongIdentity(song).matches);
    await db.saveCustomSong(song);
    recommendationEngine.invalidateCatalogCache();
    audioHandler.updateSongInQueue(song);
    await _reloadFromDb();
    notifyListeners();
    unawaited(
      CloudSyncService.instance.pushSongToCloud(song).then((ok) async {
        if (ok) await db.markSynced(song.songKey);
      }),
    );
    return song;
  }

  /// Imports YouTube playlist tracks that are not already in SQLite (including removed),
  /// resolving stream URLs & artwork via JioSaavn and pushing to cloud.
  Future<int> importYouTubeTracks(
    List<YouTubePlaylistTrack> tracks,
    String category, {
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (tracks.isEmpty) return 0;

    final allExisting = await db.getAllSongs(includeRemoved: true);
    final toInsert = <Song>[];
    final quality = audioHandler.qualityNotifier.value;
    var done = 0;

    for (final yt in tracks) {
      if (isCancelled?.call() ?? false) return 0;
      if (YouTubePlaylistService.isDuplicateTrack(yt, allExisting)) {
        done += 1;
        onProgress?.call(done, tracks.length);
        continue;
      }

      var song = Song(
        songKey: yt.songKey,
        title: yt.title,
        artist: yt.artist,
        mood: 'Imported',
        genre: 'YouTube',
        category: category,
        imageUrl: yt.thumbnailUrl,
        isNew: true,
        isCustom: true,
        pendingSync: true,
        createdAt: DateTime.now().millisecondsSinceEpoch + done,
      );

      try {
        final resolved = await JioSaavnService.instance.resolveTrackForSong(
          song,
        );
        if (resolved != null) {
          song = song.copyWith(
            streamUrl: resolved.bestUrlForQuality(quality),
            imageUrl: resolved.imageUrl ?? song.imageUrl,
            apiId: resolved.id,
          );
        }
      } catch (_) {
        // Keep metadata even if JioSaavn resolution fails offline; it resolves on play.
      }

      toInsert.add(song);
      allExisting.add(song);
      done += 1;
      onProgress?.call(done, tracks.length);
    }

    if (isCancelled?.call() ?? false) return 0;
    if (toInsert.isNotEmpty) {
      await db.upsertSongs(toInsert);
      recommendationEngine.invalidateCatalogCache();
      await _reloadFromDb();
      notifyListeners();
      for (final s in toInsert) {
        unawaited(CloudSyncService.instance.pushSongToCloud(s));
      }
    }

    return toInsert.length;
  }

  Future<void> downloadSong(Song song) async {
    if (_downloadProgress.containsKey(song.songKey)) return;
    _downloadProgress[song.songKey] = 0.0;
    notifyListeners();

    try {
      await OfflineDownloadService.instance.downloadSong(
        song,
        db,
        quality: audioHandler.qualityNotifier.value,
        onProgress: (progress) {
          _downloadProgress[song.songKey] = progress.clamp(0.0, 1.0);
          notifyListeners();
        },
      );
      await _reloadFromDb();
    } finally {
      _downloadProgress.remove(song.songKey);
      notifyListeners();
    }
  }

  Future<void> deleteDownload(Song song) async {
    await OfflineDownloadService.instance.deleteDownload(song, db);
    await _reloadFromDb();
    notifyListeners();
  }

  Future<void> setAudioQuality(AudioQuality quality) async {
    await audioHandler.setQuality(quality);
    notifyListeners();
  }

  void toggleBatterySaver() {
    _isBatterySaver = !_isBatterySaver;
    notifyListeners();
  }

  Future<void> toggleTheme() async {
    _isDarkMode = !_isDarkMode;
    SpotifyColors.setDarkMode(_isDarkMode);
    themeNotifier.value = _isDarkMode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(darkModePreferenceKey, _isDarkMode);
  }

  @override
  void dispose() {
    audioHandler.currentSongNotifier.removeListener(_onCurrentSongChanged);
    audioHandler.recommendedQueue = null;
    audioHandler.rankUpcoming = null;
    audioHandler.onRecordListenOutcome = null;
    audioHandler.onAutoplayRefillNeeded = null;
    audioHandler.historyRevision.removeListener(_onHistoryChanged);
    sleepTimer.dispose();
    audioAnalysisQueue.dispose();
    themeNotifier.dispose();
    super.dispose();
  }
}
