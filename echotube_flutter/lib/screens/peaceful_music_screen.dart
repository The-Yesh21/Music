import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../models/song.dart';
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

  @override
  void initState() {
    super.initState();
    _loadMore();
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

  Song _toPlayableSong(_Upload video) {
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

    return Song(
      songKey: 'essential_classics::${video.id}',
      title: clean,
      artist: artist,
      mood: 'Peaceful / Classical',
      genre: 'Classical',
      category: 'Happy',
      imageUrl: video.thumbnail,
      isNew: false,
      createdAt: 0,
    );
  }

  Future<void> _playUpload(_Upload video) async {
    final ctrl = widget.controller;
    if (ctrl != null) {
      final queue = _uploads.map(_toPlayableSong).toList();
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
    return Scaffold(
      appBar: AppBar(title: const Text('Peaceful Music')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              itemCount: _uploads.length + 2,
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
                      if (widget.controller != null && _uploads.isNotEmpty)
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
                                    final queue =
                                        _uploads.map(_toPlayableSong).toList();
                                    widget.controller!.playSongsList(
                                      queue,
                                      shuffle: false,
                                    );
                                  },
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: const Text(
                                    'Play in Background',
                                    style:
                                        TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              OutlinedButton.icon(
                                onPressed: () {
                                  final queue =
                                      _uploads.map(_toPlayableSong).toList();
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
                if (index > _uploads.length) {
                  if (_loading) {
                    return const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (_hasMore) {
                    return TextButton(
                      onPressed: _loadMore,
                      child: Text(
                        _failed
                            ? 'Couldn’t load uploads · Retry'
                            : 'Load more uploads',
                      ),
                    );
                  }
                  return _uploads.isEmpty
                      ? const Center(
                          child: Text('No public uploads available.'),
                        )
                      : const SizedBox.shrink();
                }
                final video = _uploads[index - 1];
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
