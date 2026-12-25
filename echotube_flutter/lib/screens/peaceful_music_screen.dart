import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/youtube_playlist_service.dart';
import '../services/taste_engine.dart';
import '../data/database_helper.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../models/song.dart';
import '../services/google_drive_audio_service.dart';
import '../services/audio_dsp_service.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';

const _uploadsPlaylist = 'UUohcCsF4Eon2BWj3_QD__YQ';
typedef _Upload = ({String id, String title, String thumbnail});

class PeacefulMusicScreen extends StatefulWidget {
  const PeacefulMusicScreen({
    super.key,
    required this.onPlaybackOpened,
    this.controller,
    this.reduceMotion = false,
  });

  final VoidCallback onPlaybackOpened;
  final AppController? controller;
  final bool reduceMotion;

  static Route<void> route({
    required VoidCallback onPlaybackOpened,
    AppController? controller,
    required bool reduceMotion,
  }) {
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 250);
    return PageRouteBuilder<void>(
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      pageBuilder: (_, _, _) => PeacefulMusicScreen(
        onPlaybackOpened: onPlaybackOpened,
        controller: controller,
        reduceMotion: reduceMotion,
      ),
      transitionsBuilder: (_, animation, _, child) {
        if (reduceMotion) return child;
        final eased = animation.drive(CurveTween(curve: Curves.easeOutCubic));
        return FadeTransition(
          opacity: eased,
          child: SlideTransition(
            position: eased.drive(
              Tween(begin: const Offset(0, 0.035), end: Offset.zero),
            ),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<PeacefulMusicScreen> createState() => _PeacefulMusicScreenState();
}

class _PeacefulMusicScreenState extends State<PeacefulMusicScreen> {
  final _uploads = <_Upload>[];
  final _client = http.Client();
  bool _loading = true;
  bool _saved = true;
  String _query = '';
  bool _personalized = false;
  Map<String, double> _affinity = {};
  SharedPreferences? _prefs;
  DriveFolderCatalog _driveCatalog = DriveFolderCatalog.empty;
  bool _driveLoading = false;
  bool _onlyDrive = false;

  @override
  void initState() {
    super.initState();
    _syncCatalog();
    _refreshDriveCatalog();
  }

  Future<void> _refreshDriveCatalog({bool forceRefresh = false}) async {
    final drive = GoogleDriveAudioService.instance;
    if (!drive.isConfigured) return;
    if (mounted) setState(() => _driveLoading = true);
    try {
      final catalog = await drive.fetchCatalog(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        _driveCatalog = catalog;
        if (catalog.files.isEmpty) {
          _onlyDrive = false;
        }
      });
    } finally {
      if (mounted) setState(() => _driveLoading = false);
    }
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  static List<_Upload> _readUploads(Map<String, dynamic> data) {
    return [
      for (final item in data['items'] as List)
        if (item case {'id': String id, 'title': String title})
          (
            id: id,
            title: title,
            thumbnail:
                item['thumbnail'] as String? ??
                'https://i.ytimg.com/vi/$id/mqdefault.jpg',
          ),
    ];
  }

  Future<void> _syncCatalog() async {
    const key = 'essential_uploads_v1';
    final merged = <String, _Upload>{};
    void merge(String json) {
      final items = _readUploads(jsonDecode(json) as Map<String, dynamic>);
      for (final item in items) {
        merged[item.id] = item;
      }
    }

    void publish() {
      if (!mounted) return;
      setState(() {
        _uploads
          ..clear()
          ..addAll(merged.values);
        _loading = false;
      });
    }

    try {
      merge(
        await rootBundle.loadString('assets/peaceful_music.json', cache: false),
      );
      if (!mounted) return;
      _prefs = await SharedPreferences.getInstance();
      merge(_prefs!.getString(key) ?? '{"items":[]}');
    } catch (_) {
      // A damaged cache must not prevent a live refresh.
    }
    publish();
    if (!mounted) return;
    unawaited(_loadTaste());
    final fresh = <String, _Upload>{};
    try {
      String? cursor;
      final cursors = <String>{};
      do {
        final uri = Uri.https(
          'music-53zs.vercel.app',
          '/api/peaceful-music',
          cursor == null ? null : {'cursor': cursor},
        );
        final response = await _client
            .get(uri)
            .timeout(const Duration(seconds: 8));
        if (!mounted || response.statusCode != 200) break;
        final data =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        for (final item in _readUploads(data)) {
          fresh[item.id] = item;
        }
        cursor = data['nextCursor'] as String?;
      } while (cursor != null && cursors.add(cursor));
    } catch (_) {
      // Keep pages already received.
    }
    if (!mounted) return;
    // The deployed endpoint can serve an older snapshot without an API key.
    try {
      final uri = Uri.https('www.youtube.com', '/playlist', {
        'list': _uploadsPlaylist,
        'hl': 'en',
      });
      final response = await _client
          .get(uri)
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      if (response.statusCode == 200) {
        final latest = YouTubePlaylistService.parsePlaylistTracksFromHtml(
          utf8.decode(response.bodyBytes),
          preserveUploads: true,
        );
        for (final video in latest) {
          if (video.videoId.isEmpty) continue;
          fresh[video.videoId] = (
            id: video.videoId,
            title: video.title,
            thumbnail: 'https://i.ytimg.com/vi/${video.videoId}/mqdefault.jpg',
          );
        }
      }
    } catch (_) {
      // Offline browsing still includes every bundled recording.
    }
    if (!mounted || fresh.isEmpty) return;
    final additions = fresh.values
        .where((v) => !merged.containsKey(v.id))
        .toList();
    final previous = merged.values.toList();
    merged.clear();
    for (final video in [...additions, ...previous]) {
      merged[video.id] = fresh[video.id] ?? video;
    }
    _saved = false;
    publish();
    if (additions.isNotEmpty) unawaited(_loadTaste());
    await _prefs?.setString(
      key,
      jsonEncode({
        'items': [
          for (final item in merged.values)
            {'id': item.id, 'title': item.title},
        ],
      }),
    );
  }

  Future<void> _loadTaste() async {
    final controller = widget.controller;
    if (controller == null) return;
    final events = await controller.db.getRecentContextEvents();
    if (!mounted) return;
    final songs = _uploads
        .map((v) => _toPlayableSong(v).copyWith(title: v.title))
        .toList();
    final summary = TasteEngine.instance.buildContextSummary(songs, events);
    final weights = <String, double>{};
    for (final song in songs) {
      final score = summary.songContextScores[song.songKey] ?? 0;
      if (score == 0) continue;
      for (final word in _terms(song.title)) {
        weights[word] = (weights[word] ?? 0) + score;
      }
    }
    setState(() {
      _affinity = {
        for (final song in songs)
          song.songKey.substring('essential_classics::'.length):
              _terms(song.title)
                  .fold<double>(0, (sum, term) => sum + (weights[term] ?? 0)) -
              (summary.songContextScores.containsKey(song.songKey) ? 2 : 0),
      };
    });
  }

  Set<String> _terms(String title) => RegExp(r'[a-zäöü]{4,}')
      .allMatches(title.toLowerCase())
      .map((m) => m[0]!)
      .where(
        (word) => !const {
          'classical',
          'music',
          'with',
          'that',
          'from',
          'your',
          'this',
        }.contains(word),
      )
      .toSet();

  Song _toPlayableSong(_Upload video, {DriveAudioFile? driveFile}) {
    var clean = video.title.split('|').first.trim();
    clean = clean
        .replaceAll(RegExp(r"^That's Why\s+", caseSensitive: false), '')
        .replaceAll(RegExp(r'\bis PERFECT for\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty) clean = video.title;

    final composerMatch = RegExp(
      r'\b(Mozart|Bach|Beethoven|Tchaikovsky|Chopin|Debussy|Vivaldi|Grieg|Handel|Händel|Schubert|Brahms|Liszt)\b',
      caseSensitive: false,
    ).firstMatch(video.title);
    final artist = composerMatch?.group(1) ?? 'Essential Classics';
    final matchedDrive =
        driveFile ??
        _driveCatalog.matchUpload(youtubeId: video.id, title: video.title);
    final driveStreamUrl =
        matchedDrive != null && GoogleDriveAudioService.instance.isConfigured
        ? matchedDrive.streamUrl(GoogleDriveAudioService.apiKey)
        : null;

    return Song(
      songKey: 'essential_classics::${video.id}',
      title: clean,
      artist: artist,
      mood: 'Peaceful / Classical',
      genre: 'Classical',
      category: 'Happy',
      imageUrl: video.thumbnail,
      streamUrl: driveStreamUrl,
      isNew: false,
      createdAt: 0,
    );
  }

  Song _toDriveOnlySong(DriveAudioFile file) {
    final ytId = file.youtubeId;
    return Song(
      songKey: (ytId != null && ytId.isNotEmpty)
          ? 'essential_classics::$ytId'
          : 'gdrive::${file.id}',
      title: file.displayTitle,
      artist: 'Essential Classics',
      mood: 'Peaceful / Classical',
      genre: 'Classical',
      category: 'Happy',
      imageUrl: (ytId != null && ytId.isNotEmpty)
          ? 'https://i.ytimg.com/vi/$ytId/mqdefault.jpg'
          : null,
      streamUrl: file.streamUrl(GoogleDriveAudioService.apiKey),
      isNew: false,
      createdAt: 0,
    );
  }

  List<_Upload> get _visibleUploads {
    final videos = _uploads
        .where(
          (v) =>
              v.title.toLowerCase().contains(_query) &&
              (!_onlyDrive ||
                  _driveCatalog.matchUpload(youtubeId: v.id, title: v.title) !=
                      null),
        )
        .toList();
    if (_personalized && _affinity.values.any((score) => score != 0)) {
      videos.sort(
        (a, b) => (_affinity[b.id] ?? 0).compareTo(_affinity[a.id] ?? 0),
      );
    }
    return videos;
  }

  List<DriveAudioFile> get _unmatchedDriveFiles {
    final matchedIds = <String>{};
    for (final video in _uploads) {
      final match = _driveCatalog.matchUpload(
        youtubeId: video.id,
        title: video.title,
      );
      if (match != null) matchedIds.add(match.id);
    }
    return _driveCatalog.files
        .where(
          (file) =>
              !matchedIds.contains(file.id) &&
              file.displayTitle.toLowerCase().contains(_query),
        )
        .toList();
  }

  List<Song> _buildBackgroundQueue() {
    final driveSongs = <Song>[];

    final seenKeys = <String>{};

    for (final video in _visibleUploads) {
      final match = _driveCatalog.matchUpload(
        youtubeId: video.id,
        title: video.title,
      );
      final song = _toPlayableSong(video, driveFile: match);
      if (seenKeys.add(song.songKey)) {
        if (match != null) {
          driveSongs.add(song);
        }
      }
    }

    for (final extra in _unmatchedDriveFiles) {
      final song = _toDriveOnlySong(extra);
      if (seenKeys.add(song.songKey)) {
        driveSongs.add(song);
      }
    }

    return driveSongs;
  }

  Future<void> _playUpload(
    _Upload video, {
    bool shuffle = false,
    bool embed = false,
  }) async {
    final ctrl = widget.controller;
    final driveMatch = _driveCatalog.matchUpload(
      youtubeId: video.id,
      title: video.title,
    );
    if (!embed && ctrl != null && driveMatch != null) {
      final queue = _buildBackgroundQueue();
      final chosen = _toPlayableSong(video);
      await ctrl.playSong(
        chosen,
        queue: queue,
        source: PlaybackSource.peaceful,
      );
      return;
    }

    final url = Uri.https('www.youtube.com', '/watch', {
      'v': video.id,
      'list': _uploadsPlaylist,
      if ((_prefs?.getInt('classics_position_${video.id}') ?? 0) > 0)
        't': '${_prefs!.getInt('classics_position_${video.id}')}s',
    });
    if (!embed ||
        (!kIsWeb &&
            defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      await _openYouTube(url);
      return;
    }
    final queue = _visibleUploads;
    final start = queue.indexWhere((v) => v.id == video.id);
    if (start < 0) return;
    await ctrl?.audioHandler.pause();
    if (!mounted) return;
    widget.onPlaybackOpened();
    if (shuffle) queue.shuffle();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: widget.reduceMotion
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => _ClassicsPlayer(
        queue: queue,
        start: shuffle ? 0 : start,
        prefs: _prefs,
        db: ctrl?.db,
        onHistoryChanged: ctrl == null
            ? null
            : () => ctrl.audioHandler.historyRevision.value++,
        open: _openYouTube,
      ),
    );
    if (mounted) await _loadTaste();
  }

  Future<void> _openYouTube(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) {
        if (mounted) {
          await widget.controller?.audioHandler.pause();
          if (mounted) widget.onPlaybackOpened();
        }
        return;
      }
    } on Exception {
      // Launchers may return false or throw when the device has no URL handler.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Couldn’t open YouTube on this device.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleUploads = _visibleUploads;
    final extraDriveFiles = _unmatchedDriveFiles;
    final totalRows = extraDriveFiles.length + visibleUploads.length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Peaceful Music'),
        actions: [
          if (GoogleDriveAudioService.instance.isConfigured)
            IconButton(
              tooltip: 'Refresh Google Drive mixes',
              onPressed: _driveLoading
                  ? null
                  : () => _refreshDriveCatalog(forceRefresh: true),
              icon: _driveLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_sync_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              itemCount: totalRows + 2,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Material(
                        color: SpotifyColors.accentSurface,
                        borderRadius: BorderRadius.circular(16),
                        child: ListTile(
                          leading: Icon(
                            Icons.album_outlined,
                            color: SpotifyColors.orangeAccent,
                          ),
                          title: Text(
                            'Essential Classics',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          subtitle: Text(
                            !_saved
                                ? '${_uploads.length} uploads · Open playlist on YouTube'
                                : 'Showing the saved catalog · ${_uploads.length} uploads',
                          ),
                          trailing: const Icon(Icons.open_in_new_rounded),
                          onTap: () => _openYouTube(
                            Uri.https('www.youtube.com', '/playlist', {
                              'list': _uploadsPlaylist,
                            }),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search Essential Classics',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (value) =>
                            setState(() => _query = value.trim().toLowerCase()),
                      ),
                      if (widget.controller case final controller?)
                        ListenableBuilder(
                          listenable: controller,
                          builder: (_, _) => SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Exclude from Taste'),
                            subtitle: const Text(
                              'Keep your history and leave these plays out of your recommendations.',
                            ),
                            value: controller.excludePeacefulFromTaste,
                            onChanged: controller.setExcludePeacefulFromTaste,
                          ),
                        ),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilterChip(
                            label: const Text('For you'),
                            selected: _personalized,
                            onSelected: (value) =>
                                setState(() => _personalized = value),
                          ),
                          if (widget.controller != null)
                            ValueListenableBuilder<EqPreset>(
                              valueListenable: widget
                                  .controller!
                                  .audioHandler
                                  .dsp
                                  .presetNotifier,
                              builder: (_, preset, _) => FilterChip(
                                label: const Text('Classical EQ'),
                                avatar: const Icon(Icons.graphic_eq),
                                selected:
                                    preset == EqPreset.classicalCompressed,
                                onSelected: (enabled) => widget
                                    .controller!
                                    .audioHandler
                                    .dsp
                                    .setPreset(
                                      enabled
                                          ? EqPreset.classicalCompressed
                                          : EqPreset.flat,
                                    ),
                              ),
                            ),
                          if (!_onlyDrive && visibleUploads.isNotEmpty) ...[
                            ActionChip(
                              label: const Text('Play all'),
                              onPressed: () =>
                                  _playUpload(visibleUploads.first),
                            ),
                            ActionChip(
                              label: const Text('Shuffle'),
                              onPressed: () => _playUpload(
                                visibleUploads.first,
                                shuffle: true,
                                embed: true,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (_driveCatalog.files.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ChoiceChip(
                                label: const Text('All Mixes'),
                                selected: !_onlyDrive,
                                onSelected: (_) =>
                                    setState(() => _onlyDrive = false),
                              ),
                              ChoiceChip(
                                label: Text(
                                  'In Drive (${_driveCatalog.files.length})',
                                ),
                                selected: _onlyDrive,
                                onSelected: (_) =>
                                    setState(() => _onlyDrive = true),
                              ),
                            ],
                          ),
                        ),
                      if (_onlyDrive &&
                          widget.controller != null &&
                          (visibleUploads.isNotEmpty ||
                              extraDriveFiles.isNotEmpty))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: SpotifyColors.orangeAccent,
                                    foregroundColor: SpotifyColors.onAccent,
                                  ),
                                  onPressed: () {
                                    final queue = _buildBackgroundQueue();
                                    widget.controller!.playSongsList(
                                      queue,
                                      shuffle: false,
                                      source: PlaybackSource.peaceful,
                                    );
                                  },
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: Text(
                                    _driveCatalog.files.isNotEmpty
                                        ? 'Play Full Drive Mixes'
                                        : 'Play in Background',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              OutlinedButton.icon(
                                onPressed: () {
                                  final queue = _buildBackgroundQueue();
                                  widget.controller!.playSongsList(
                                    queue,
                                    shuffle: true,
                                    source: PlaybackSource.peaceful,
                                  );
                                },
                                icon: const Icon(Icons.shuffle_rounded),
                                label: const Text('Shuffle'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                }
                if (index > totalRows) {
                  if (_loading) {
                    return const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  return totalRows == 0
                      ? const Center(
                          child: Text('No public uploads available.'),
                        )
                      : const SizedBox.shrink();
                }

                final rowIdx = index - 1;
                if (rowIdx < extraDriveFiles.length) {
                  final file = extraDriveFiles[rowIdx];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      width: 80,
                      height: 48,
                      decoration: BoxDecoration(
                        color: SpotifyColors.elevated,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.cloud_done_rounded,
                        color: SpotifyColors.orangeAccent,
                      ),
                    ),
                    title: Text(file.displayTitle),
                    subtitle: Text(
                      'Full Audio · ${file.sizeLabel}',
                      style: TextStyle(
                        color: SpotifyColors.orangeAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    trailing: const Icon(Icons.play_arrow_rounded),
                    onTap: () {
                      final ctrl = widget.controller;
                      if (ctrl == null) return;
                      ctrl.playSong(
                        _toDriveOnlySong(file),
                        queue: _buildBackgroundQueue(),
                        source: PlaybackSource.peaceful,
                      );
                    },
                  );
                }

                final video = visibleUploads[rowIdx - extraDriveFiles.length];
                final driveMatch = _driveCatalog.matchUpload(
                  youtubeId: video.id,
                  title: video.title,
                );
                final tile = ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: SizedBox(
                    width: 80,
                    height: 48,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.network(
                        video.thumbnail,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.music_note_rounded),
                      ),
                    ),
                  ),
                  title: Text(video.title),
                  subtitle: driveMatch != null
                      ? Text(
                          'Full Audio in Drive · ${driveMatch.sizeLabel}',
                          style: TextStyle(
                            color: SpotifyColors.orangeAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : null,
                  trailing: IconButton(
                    tooltip: 'Play inside EchoTube',
                    icon: const Icon(Icons.ondemand_video_rounded),
                    onPressed: () => _playUpload(video, embed: true),
                  ),
                  onTap: () => _playUpload(video),
                );
                if (widget.reduceMotion ||
                    MediaQuery.disableAnimationsOf(context)) {
                  return tile;
                }
                return TweenAnimationBuilder<double>(
                  key: ValueKey(video.id),
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: tile,
                  builder: (_, progress, child) => Opacity(
                    opacity: progress,
                    child: Transform.translate(
                      offset: Offset(0, 6 * (1 - progress)),
                      child: child,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ClassicsPlayer extends StatefulWidget {
  const _ClassicsPlayer({
    required this.queue,
    required this.start,
    required this.prefs,
    required this.db,
    required this.onHistoryChanged,
    required this.open,
  });
  final List<_Upload> queue;
  final int start;
  final SharedPreferences? prefs;
  final DatabaseHelper? db;
  final VoidCallback? onHistoryChanged;
  final Future<void> Function(Uri url) open;

  @override
  State<_ClassicsPlayer> createState() => _ClassicsPlayerState();
}

class _ClassicsPlayerState extends State<_ClassicsPlayer> {
  late int index = widget.start;
  _Upload get video => widget.queue[index];
  String get bookmark => 'classics_position_${video.id}';
  final clock = Stopwatch();
  late final YoutubePlayerController player;
  late final StreamSubscription<YoutubePlayerValue> states;
  late final StreamSubscription<YoutubeVideoState> positions;
  int seconds = 0;
  int duration = 0;
  bool automatic = false;
  bool active = false;
  bool finished = false;
  bool failed = false;
  Timer? startupTimer;
  bool slow = false;

  @override
  void initState() {
    super.initState();
    seconds = widget.prefs?.getInt(bookmark) ?? 0;
    player = YoutubePlayerController.fromVideoId(
      videoId: video.id,
      autoPlay: true,
      startSeconds: seconds.toDouble(),
    );
    startupTimer = Timer(const Duration(seconds: 12), () {
      if (mounted && !active) setState(() => slow = true);
    });
    states = player.stream.listen((state) {
      if (!mounted || finished) return;
      final meta = state.metaData;
      if (meta.videoId.isNotEmpty && meta.videoId != video.id) return;
      if (meta.duration.inSeconds > 0) duration = meta.duration.inSeconds;
      if (state.playerState == PlayerState.playing && !state.hasError) {
        active = true;
        clock.start();
      } else {
        clock.stop();
      }
      if (failed != state.hasError || (active && slow)) {
        setState(() {
          failed = state.hasError;
          if (active) slow = false;
        });
      }
      if (state.playerState == PlayerState.ended && active && !failed) {
        _move(1, ended: true);
      }
    });
    positions = player.videoStateStream.listen((state) {
      if (!active || finished) return;
      final next = state.position.inSeconds;
      if (next ~/ 10 != seconds ~/ 10 && duration >= 600) {
        widget.prefs?.setInt(bookmark, next);
      }
      seconds = next;
    });
  }

  void _save({bool ended = false, bool skipped = false}) {
    if (finished) return;
    finished = true;
    clock.stop();
    if (!active || failed) return;
    if (ended || (duration > 0 && seconds >= duration - 5)) {
      widget.prefs?.remove(bookmark);
    } else if (duration >= 600) {
      widget.prefs?.setInt(bookmark, seconds);
    }
    final ms = clock.elapsedMilliseconds;
    if (ms < 500) return;
    final score = TasteEngine.listenScore(
      listenedMs: ms,
      durationMs: duration * 1000,
      skipped: skipped,
      automatic: automatic,
    );
    final now = DateTime.now();
    final onHistoryChanged = widget.onHistoryChanged;
    widget.db
        ?.recordContextEvent(
          ListeningContextEvent(
            songKey: 'essential_classics::${video.id}',
            dayPhase: TasteEngine.instance.currentDayPhase(now: now).name,
            hourOfDay: now.hour,
            listenedMs: ms,
            durationMs: duration * 1000,
            automatic: automatic,
            source: PlaybackSource.peaceful,
            endReason: failed
                ? PlaybackEndReason.error
                : ended
                ? PlaybackEndReason.completed
                : skipped
                ? PlaybackEndReason.skipped
                : PlaybackEndReason.stopped,
            wasEarlySkip: !failed && score < 0,
            wasRepeat: false,
            playedAt: now.millisecondsSinceEpoch,
          ),
        )
        .then((_) => onHistoryChanged?.call());
  }

  void _move(int offset, {bool ended = false}) {
    _save(ended: ended, skipped: !ended);
    final target = index + offset;
    if (target >= widget.queue.length || target < 0) return;
    setState(() {
      index = target;
      automatic = ended;
      active = false;
      failed = false;
      slow = false;
      finished = false;
      clock.reset();
      duration = 0;
      seconds = widget.prefs?.getInt(bookmark) ?? 0;
    });
    startupTimer?.cancel();
    startupTimer = Timer(const Duration(seconds: 12), () {
      if (mounted && !active) setState(() => slow = true);
    });
    player.loadVideoById(videoId: video.id, startSeconds: seconds.toDouble());
  }

  @override
  void dispose() {
    startupTimer?.cancel();
    _save();
    states.cancel();
    positions.cancel();
    player.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) _save();
      },
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(video.title),
                subtitle: Text('${index + 1} of ${widget.queue.length}'),
                trailing: IconButton(
                  tooltip: 'Close player',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              YoutubePlayer(controller: player),
              if (failed || slow)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'The embedded player could not start. Use Watch on YouTube below to play the original recording.',
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Previous',
                    onPressed: index > 0 ? () => _move(-1) : null,
                    icon: const Icon(Icons.skip_previous),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Watch on YouTube'),
                    onPressed: () {
                      final url = Uri.https('www.youtube.com', '/watch', {
                        'v': video.id,
                        't': '${seconds}s',
                      });
                      Navigator.pop(context);
                      widget.open(url);
                    },
                  ),
                  IconButton(
                    tooltip: 'Next',
                    onPressed: index + 1 < widget.queue.length
                        ? () => _move(1)
                        : null,
                    icon: const Icon(Icons.skip_next),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
