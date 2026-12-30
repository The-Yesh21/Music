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

  Future<void> init({
    SharedPreferences? existingPreferences,
    void Function(double progress, String message)? onProgress,
  }) async {
    _isLoading = true;
    startupFailed = false;
    notifyListeners();

    void report(double progress, String message) {
      onProgress?.call(progress, message);
      debugPrint('Splash: $message (${(progress * 100).toStringAsFixed(0)}%)');
    }

    try {
      const waitLimit = Duration(seconds: 10);
      report(0.05, 'Initializing preferences…');
      final prefs = existingPreferences ??
          await SharedPreferences.getInstance().timeout(waitLimit);
      report(0.10, 'Preferences loaded');

      excludePeacefulFromTaste = prefs.getBool(_peacefulTastePref) ?? false;
      favoriteArtists = prefs.getStringList('favorite_artists_v1') ?? const [];
      favoriteMoods = prefs.getStringList('favorite_moods_v2') ?? const [];
      needsArtistSetup = prefs.getBool('taste_onboarding_v2') != true;
      _isDarkMode = prefs.getBool(darkModePreferenceKey) ?? _isDarkMode;
      SpotifyColors.setDarkMode(_isDarkMode);
      themeNotifier.value = _isDarkMode;

      report(0.20, 'Opening database…');
      await _reloadFromDb(timeout: waitLimit);
      report(0.35, 'Database loaded');
      if (_songs.isEmpty) {
        report(0.40, 'Seeding music catalog…');
        final rawJson = await rootBundle.loadString(
          'assets/categorized_songs.json',
        );
        await db.seedFromAssetJson(rawJson).timeout(waitLimit);
        report(0.55, 'Catalog seeded');
        await _reloadFromDb(timeout: waitLimit);
        report(0.65, 'Library loaded');
      }
      report(0.75, 'Building recommendations…');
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
    report(0.85, 'Finalizing…');
    if (!needsArtistSetup) unawaited(refreshDiscovery());
    unawaited(syncNow());
    report(0.95, 'Syncing with cloud…');
    // Give a moment for final progress to show
    await Future.delayed(const Duration(milliseconds: 200));
    report(1.0, 'Ready!');
  }

  void _onCurrentSongChanged() {
    _recomputeRecommendations();
    notifyListeners();
  }