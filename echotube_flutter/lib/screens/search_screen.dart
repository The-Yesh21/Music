import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../models/song.dart';
import '../services/audio_recognition_service.dart';
import '../services/jiosaavn_service.dart';
import '../services/smart_search_service.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';
import '../widgets/youtube_import_sheet.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _textController = TextEditingController();
  Timer? _debounce;
  List<SmartSearchResult> _results = const [];
  bool _isSearching = false;
  String? _error;
  int _searchGeneration = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _textController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _searchGeneration++;
      setState(() {
        _results = const [];
        _isSearching = false;
        _error = null;
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 400), () {
      _performSearch(trimmed);
    });
  }

  Future<void> _performSearch(String query) async {
    final generation = ++_searchGeneration;
    setState(() {
      _isSearching = true;
      _error = null;
    });

    try {
      final tracks = await SmartSearchService.instance.search(
        query,
        localLibrary: widget.controller.songs,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _results = tracks;
        _isSearching = false;
      });
    } catch (e) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _error = 'Could not fetch search results. Check your connection.';
        _isSearching = false;
      });
    }
  }

  Future<void> _openAudioSearch() async {
    final recognition = AudioRecognitionService.instance;
    final permState = await recognition.ensureMicPermission();
    if (!mounted) return;

    if (permState == MicPermissionState.denied) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Microphone permission is needed for Audio Search. Grant it in Settings if previously denied.',
          ),
        ),
      );
      return;
    }

    if (widget.controller.audioHandler.isPlaying) {
      await widget.controller.audioHandler.pause();
    }
    if (!mounted) return;

    final match = await showModalBottomSheet<AudioMatchResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SpotifyColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _AudioSearchModal(),
    );
    if (match == null || !mounted) return;

    final resolvedQuery = '${match.title} ${match.artist}'.trim();
    _textController.text = resolvedQuery;
    setState(() {
      _isSearching = true;
      _error = null;
    });

    try {
      final hits = await SmartSearchService.instance.searchByIdentifiedTrack(
        title: match.title,
        artist: match.artist,
        localLibrary: widget.controller.songs,
        sourceLabel: 'Matched via ${match.provider}',
      );
      if (!mounted) return;
      setState(() {
        _results = hits;
        _isSearching = false;
      });
      if (hits.isNotEmpty) {
        await widget.controller.playSearchTrack(hits.first.track);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Found "${match.title}", but JioSaavn search failed.';
        _isSearching = false;
      });
    }
  }

  Future<void> _playSearchResult(JioSaavnTrack track) async {
    try {
      final similarCount = await widget.controller.playSearchTrack(track);
      if (!mounted) return;
      if (similarCount > 0) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(
                'Playing "${track.title}" • $similarCount similar tracks queued',
              ),
            ),
          );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not play "${track.title}".')),
      );
    }
  }

  Future<void> _showAddToMoodSheet(JioSaavnTrack track) async {
    final existing = widget.controller.findLibrarySongForTrack(track);

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  existing != null
                      ? '"${track.title}" (In ${existing.category})'
                      : 'Save "${track.title}" to Mood',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: SpotifyColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 16),
                ...kCategories.map(
                  (category) {
                    final alreadyHere = existing?.category == category;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        tileColor: SpotifyColors.elevated,
                        leading: CircleAvatar(
                          backgroundColor:
                              moodColor(category).withValues(alpha: 0.2),
                          child: Icon(
                            Icons.library_music_rounded,
                            color: moodColor(category),
                            size: 20,
                          ),
                        ),
                        title: Text(
                          category,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        trailing: Icon(
                          alreadyHere
                              ? Icons.check_circle_rounded
                              : Icons.add_circle_outline_rounded,
                          color: alreadyHere ? SpotifyColors.spotifyGreen : null,
                        ),
                        onTap: () async {
                          Navigator.of(ctx).pop();
                          await widget.controller
                              .addSearchTrackToCategory(track, category);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context)
                            ..hideCurrentSnackBar()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Saved "${track.title}" to $category',
                                ),
                              ),
                            );
                        },
                      ),
                    );
                  },
                ),
                if (existing != null) ...[
                  const SizedBox(height: 4),
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.45),
                      ),
                    ),
                    tileColor: const Color(0xFFEF4444).withValues(alpha: 0.1),
                    leading: const CircleAvatar(
                      backgroundColor: Color(0x33EF4444),
                      child: Icon(
                        Icons.playlist_remove_rounded,
                        color: Color(0xFFEF4444),
                        size: 20,
                      ),
                    ),
                    title: Text(
                      'Remove from ${existing.category}',
                      style: const TextStyle(
                        color: Color(0xFFEF4444),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await widget.controller.removeSong(existing);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text(
                              'Removed "${existing.title}" from ${existing.category}',
                            ),
                            action: SnackBarAction(
                              label: 'UNDO',
                              onPressed: () =>
                                  widget.controller.restoreSong(existing),
                            ),
                          ),
                        );
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasQuery = _textController.text.trim().isNotEmpty;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Search',
                    style: TextStyle(
                      color: SpotifyColors.textPrimary,
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () =>
                      showYouTubeImportSheet(context, widget.controller),
                  icon: Icon(
                    Icons.playlist_add_rounded,
                    size: 18,
                    color: SpotifyColors.orangeAccent,
                  ),
                  label: Text(
                    'YT Playlist',
                    style: TextStyle(
                      color: SpotifyColors.orangeAccent,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _textController,
              onChanged: _onQueryChanged,
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w500,
              ),
              decoration: InputDecoration(
                hintText: 'Search songs, artists, or lyrics...',
                hintStyle: TextStyle(
                  color: Colors.black.withValues(alpha: 0.65),
                  fontWeight: FontWeight.w500,
                ),
                prefixIcon: const Icon(Icons.search_rounded, color: Colors.black),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasQuery)
                      IconButton(
                        onPressed: () {
                          _textController.clear();
                          _onQueryChanged('');
                        },
                        icon: const Icon(Icons.close_rounded, color: Colors.black),
                        tooltip: 'Clear search',
                      ),
                    IconButton(
                      onPressed: _openAudioSearch,
                      icon: Icon(
                        Icons.mic_rounded,
                        color: SpotifyColors.orangeAccent,
                      ),
                      tooltip: 'Hum or Identify Song',
                    ),
                  ],
                ),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: !hasQuery
                ? _BrowseMoodsGrid(
                    controller: widget.controller,
                    onSearchGenre: (genre) {
                      _textController.text = genre;
                      _performSearch(genre);
                    },
                  )
                : _isSearching
                    ? Center(
                        child: CircularProgressIndicator(
                          color: SpotifyColors.spotifyGreen,
                        ),
                      )
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: SpotifyColors.textSecondary,
                                ),
                              ),
                            ),
                          )
                        : _results.isEmpty
                            ? Center(
                                child: Text(
                                  'No matching tracks found',
                                  style: TextStyle(
                                    color: SpotifyColors.textSecondary,
                                  ),
                                ),
                              )
                            : ListenableBuilder(
                                listenable: widget.controller,
                                builder: (_, _) {
                                  return ListView.builder(
                                    padding: const EdgeInsets.only(bottom: 130),
                                    itemCount: _results.length,
                                    itemBuilder: (_, index) {
                                      final item = _results[index];
                                      final saved = widget.controller
                                          .findLibrarySongForTrack(item.track);
                                      return _SearchTrackTile(
                                        track: item.track,
                                        sourceLabel: item.sourceLabel,
                                        savedCategory: saved?.category,
                                        onTap: () =>
                                            _playSearchResult(item.track),
                                        onAddTap: () =>
                                            _showAddToMoodSheet(item.track),
                                      );
                                    },
                                  );
                                },
                              ),
          ),
        ],
      ),
    );
  }
}

class _BrowseMoodsGrid extends StatelessWidget {
  const _BrowseMoodsGrid({
    required this.controller,
    required this.onSearchGenre,
  });

  final AppController controller;
  final ValueChanged<String> onSearchGenre;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final cards = <_BrowseCardData>[
          _BrowseCardData(
            title: 'Happy',
            subtitle: 'Play mood mix',
            color: SpotifyColors.happy,
            isMood: true,
          ),
          _BrowseCardData(
            title: 'Lonely',
            subtitle: 'Play mood mix',
            color: SpotifyColors.lonely,
            isMood: true,
          ),
          _BrowseCardData(
            title: 'Enjoyment',
            subtitle: 'Play mood mix',
            color: SpotifyColors.enjoyment,
            isMood: true,
          ),
          ...controller.topGenres.take(5).toList().asMap().entries.map(
                (entry) => _BrowseCardData(
                  title: entry.value,
                  subtitle: 'Your top genre',
                  color: _genreColors[entry.key % _genreColors.length],
                  isMood: false,
                ),
              ),
        ];

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 130),
          children: [
            Text(
              'Browse Moods & Genres',
              style: TextStyle(
                color: SpotifyColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: cards.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.75,
              ),
              itemBuilder: (_, index) {
                final card = cards[index];
                return Material(
                  color: card.color,
                  borderRadius: BorderRadius.circular(8),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      if (card.isMood) {
                        controller.playCategory(card.title, shuffle: true);
                      } else {
                        onSearchGenre(card.title);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            card.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            card.subtitle,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  static const List<Color> _genreColors = [
    Color(0xFF0D9488),
    Color(0xFFE11D48),
    Color(0xFF7C3AED),
    Color(0xFF2563EB),
    Color(0xFFD97706),
  ];
}

class _BrowseCardData {
  const _BrowseCardData({
    required this.title,
    required this.subtitle,
    required this.color,
    required this.isMood,
  });

  final String title;
  final String subtitle;
  final Color color;
  final bool isMood;
}

class _SearchTrackTile extends StatelessWidget {
  const _SearchTrackTile({
    required this.track,
    required this.sourceLabel,
    this.savedCategory,
    required this.onTap,
    required this.onAddTap,
  });

  final JioSaavnTrack track;
  final String sourceLabel;
  final String? savedCategory;
  final VoidCallback onTap;
  final VoidCallback onAddTap;

  @override
  Widget build(BuildContext context) {
    final url = (track.imageUrl ?? '').trim();
    final isSaved = savedCategory != null && savedCategory!.isNotEmpty;
    final subtitleParts = <String>[
      track.artist,
      if (sourceLabel != 'Direct Match') sourceLabel,
      if (isSaved) 'In $savedCategory',
    ];

    return ListTile(
      onTap: onTap,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 48,
          height: 48,
          child: url.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => _fallback(),
                  errorWidget: (_, _, _) => _fallback(),
                )
              : _fallback(),
        ),
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: SpotifyColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitleParts.join(' • '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isSaved
              ? SpotifyColors.orangeAccent
              : SpotifyColors.textSecondary,
        ),
      ),
      trailing: IconButton(
        onPressed: onAddTap,
        tooltip: isSaved ? 'In $savedCategory • Change playlist' : 'Add to playlist',
        icon: Icon(
          isSaved
              ? Icons.check_circle_rounded
              : Icons.add_circle_outline_rounded,
          color: isSaved
              ? SpotifyColors.spotifyGreen
              : SpotifyColors.orangeAccent,
        ),
      ),
    );
  }

  Widget _fallback() {
    return Container(
      color: SpotifyColors.elevated,
      child: Icon(
        Icons.music_note_rounded,
        color: SpotifyColors.textSecondary,
      ),
    );
  }
}

class _AudioSearchModal extends StatefulWidget {
  const _AudioSearchModal();

  @override
  State<_AudioSearchModal> createState() => _AudioSearchModalState();
}

class _AudioSearchModalState extends State<_AudioSearchModal> {
  static const int _maxListenSeconds = 8;

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _countdownTimer;

  String? _snippetPath;
  int _secondsLeft = _maxListenSeconds;
  double _level = 0.0;
  bool _isRecording = false;
  bool _isIdentifying = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _beginListening();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _ampSub?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _beginListening() async {
    setState(() {
      _error = null;
      _secondsLeft = _maxListenSeconds;
      _isRecording = true;
      _isIdentifying = false;
    });

    try {
      final path =
          await AudioRecognitionService.instance.createTempSnippetPath();
      _snippetPath = path;
      await AudioRecognitionService.instance.startRecording(
        _recorder,
        outputPath: path,
      );

      _ampSub = _recorder
          .onAmplitudeChanged(const Duration(milliseconds: 120))
          .listen((amp) {
        if (!mounted) return;
        // Convert dBFS (~ -50..0) to 0.0..1.0 bar scale.
        final norm = ((amp.current + 50.0) / 50.0).clamp(0.05, 1.0);
        setState(() => _level = norm);
      });

      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_secondsLeft <= 1) {
          timer.cancel();
          _finishAndIdentify();
        } else {
          setState(() => _secondsLeft -= 1);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _finishAndIdentify() async {
    if (_isIdentifying) return;
    _countdownTimer?.cancel();
    await _ampSub?.cancel();
    _ampSub = null;

    setState(() {
      _isRecording = false;
      _isIdentifying = true;
      _error = null;
    });

    try {
      final stoppedPath = await _recorder.stop() ?? _snippetPath;
      if (stoppedPath == null || stoppedPath.isEmpty) {
        throw const AudioRecognitionException('No recording file captured.');
      }

      final match =
          await AudioRecognitionService.instance.identifyAudioFile(stoppedPath);
      if (!mounted) return;
      if (match == null) {
        setState(() {
          _isIdentifying = false;
          _error = 'No song match found. Try humming louder or closer to the audio.';
        });
        return;
      }
      Navigator.of(context).pop(match);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isIdentifying = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: SpotifyColors.textSecondary.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 18),
            AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 78 + (_isRecording ? _level * 26 : 0),
              height: 78 + (_isRecording ? _level * 26 : 0),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: SpotifyColors.orangeAccent.withValues(
                  alpha: _isRecording ? 0.24 : 0.14,
                ),
                border: Border.all(
                  color: SpotifyColors.orangeAccent,
                  width: 2,
                ),
              ),
              child: _isIdentifying
                  ? Padding(
                      padding: const EdgeInsets.all(22),
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: SpotifyColors.orangeAccent,
                      ),
                    )
                  : Icon(
                      _error != null
                          ? Icons.mic_off_rounded
                          : Icons.graphic_eq_rounded,
                      color: SpotifyColors.orangeAccent,
                      size: 36,
                    ),
            ),
            const SizedBox(height: 16),
            Text(
              _isIdentifying
                  ? 'Identifying melody...'
                  : _isRecording
                      ? 'Play, sing, or hum (${_secondsLeft}s)'
                      : 'Could not identify song',
              style: TextStyle(
                color: SpotifyColors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _error ??
                  'Listening for a 5–8 second snippet to match on JioSaavn.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _error != null
                    ? const Color(0xFFEF4444)
                    : SpotifyColors.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: () async {
                    _countdownTimer?.cancel();
                    try {
                      await _recorder.cancel();
                    } catch (_) {}
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  child: Text(
                    'Cancel',
                    style: TextStyle(color: SpotifyColors.textSecondary),
                  ),
                ),
                const SizedBox(width: 12),
                if (_isRecording)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: SpotifyColors.orangeAccent,
                      foregroundColor: SpotifyColors.onAccent,
                    ),
                    onPressed: _secondsLeft <= (_maxListenSeconds - 3)
                        ? _finishAndIdentify
                        : null,
                    icon: const Icon(Icons.search_rounded),
                    label: const Text('Identify Now'),
                  )
                else if (!_isIdentifying)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: SpotifyColors.orangeAccent,
                      foregroundColor: SpotifyColors.onAccent,
                    ),
                    onPressed: _beginListening,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Try Again'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
