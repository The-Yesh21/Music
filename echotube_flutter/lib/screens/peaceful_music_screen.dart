import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../models/song.dart';
import '../services/google_drive_audio_service.dart';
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
  final _seen = <String>{};
  final _client = http.Client();
  Iterator<_Upload>? _bundled;
  String? _cursor;
  bool _hasMore = true;
  bool _loading = false;
  bool _failed = false;
  DriveFolderCatalog _driveCatalog = DriveFolderCatalog.empty;
  bool _driveLoading = false;
  bool _onlyDrive = false;

  @override
  void initState() {
    super.initState();
    _loadMore();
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

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      if (_bundled == null) {
        try {
          final uri = Uri.https(
            'music-53zs.vercel.app',
            '/api/peaceful-music',
            _cursor == null ? null : {'cursor': _cursor!},
          );
          final response = await _client
              .get(uri)
              .timeout(const Duration(seconds: 8));
          if (!mounted) return;
          if (response.statusCode != 200) {
            throw StateError('Catalog unavailable');
          }
          final data = jsonDecode(
            utf8.decode(response.bodyBytes),
          ) as Map<String, dynamic>;
          final page = _readUploads(data);
          final next = data['nextCursor'] as String?;
          _uploads.addAll(page.where((video) => _seen.add(video.id)));
          _hasMore = next != null && next != _cursor;
          _cursor = next;
          return;
        } catch (_) {
          if (!mounted) return;
          final json = await rootBundle.loadString(
            'assets/peaceful_music.json',
          );
          if (!mounted) return;
          final data = jsonDecode(json) as Map<String, dynamic>;
          _bundled = _readUploads(data)
              .where((video) => !_seen.contains(video.id))
              .iterator;
          _hasMore = _bundled!.moveNext();
        }
      }
      for (var count = 0; count < 50 && _hasMore; count++) {
        final video = _bundled!.current;
        _uploads.add(video);
        _seen.add(video.id);
        _hasMore = _bundled!.moveNext();
      }
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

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
        driveFile ?? _driveCatalog.matchUpload(youtubeId: video.id, title: video.title);
    final driveStreamUrl = matchedDrive != null &&
            GoogleDriveAudioService.instance.isConfigured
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
    if (!_onlyDrive) return _uploads;
    return _uploads
        .where(
          (video) =>
              _driveCatalog.matchUpload(youtubeId: video.id, title: video.title) !=
              null,
        )
        .toList();
  }

  List<DriveAudioFile> get _unmatchedDriveFiles {
    final matchedIds = <String>{};
    for (final video in _uploads) {
      final match =
          _driveCatalog.matchUpload(youtubeId: video.id, title: video.title);
      if (match != null) matchedIds.add(match.id);
    }
    return _driveCatalog.files
        .where((file) => !matchedIds.contains(file.id))
        .toList();
  }

  List<Song> _buildBackgroundQueue() {
    final driveSongs = <Song>[];
    final fallbackSongs = <Song>[];
    final seenKeys = <String>{};

    for (final video in _visibleUploads) {
      final match =
          _driveCatalog.matchUpload(youtubeId: video.id, title: video.title);
      final song = _toPlayableSong(video, driveFile: match);
      if (seenKeys.add(song.songKey)) {
        if (match != null) {
          driveSongs.add(song);
        } else {
          fallbackSongs.add(song);
        }
      }
    }

    for (final extra in _unmatchedDriveFiles) {
      final song = _toDriveOnlySong(extra);
      if (seenKeys.add(song.songKey)) {
        driveSongs.add(song);
      }
    }

    if (driveSongs.isNotEmpty) {
      return [...driveSongs, ...fallbackSongs];
    }
    return fallbackSongs;
  }

  Future<void> _playUpload(_Upload video) async {
    final ctrl = widget.controller;
    if (ctrl != null) {
      final queue = _buildBackgroundQueue();
      final chosen = _toPlayableSong(video);
      await ctrl.playSong(chosen, queue: queue);
      return;
    }

    final url = Uri.https('www.youtube.com', '/watch', {
      'v': video.id,
      'list': _uploadsPlaylist,
    });
    if (!kIsWeb &&
        defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      await _openYouTube(url);
      return;
    }
    widget.onPlaybackOpened();
    final player = YoutubePlayerController.fromVideoId(
      videoId: video.id,
      autoPlay: true,
    );
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        sheetAnimationStyle: widget.reduceMotion
            ? AnimationStyle.noAnimation
            : null,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(video.title),
                  trailing: IconButton(
                    tooltip: 'Close player',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                YoutubePlayer(controller: player),
                TextButton.icon(
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Watch on YouTube'),
                  onPressed: () {
                    Navigator.pop(context);
                    _openYouTube(url);
                  },
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      await player.close();
    }
  }

  Future<void> _openYouTube(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) {
        if (mounted) widget.onPlaybackOpened();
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
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Essential Classics'),
                        subtitle: Text(
                          _bundled == null
                              ? 'Open the uploads playlist on YouTube'
                              : 'Showing the saved catalog · Open playlist on YouTube',
                        ),
                        trailing: const Icon(Icons.open_in_new_rounded),
                        onTap: () => _openYouTube(
                          Uri.https('www.youtube.com', '/playlist', {
                            'list': _uploadsPlaylist,
                          }),
                        ),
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
                      if (widget.controller != null &&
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
                                    );
                                  },
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: Text(
                                    _driveCatalog.files.isNotEmpty
                                        ? 'Play Full Drive Mixes'
                                        : 'Play in Background',
                                    style:
                                        const TextStyle(fontWeight: FontWeight.w700),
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
                  if (_hasMore && !_onlyDrive) {
                    return TextButton(
                      onPressed: _loadMore,
                      child: Text(
                        _failed
                            ? 'Couldn’t load uploads · Retry'
                            : 'Load more uploads',
                      ),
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
                  trailing: const Icon(Icons.play_arrow_rounded),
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
