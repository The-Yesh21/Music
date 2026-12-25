import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/song.dart';
import '../services/youtube_playlist_service.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';

Future<void> showYouTubeImportSheet(
  BuildContext context,
  AppController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (_) => _YouTubeImportSheet(controller: controller),
  );
}

class _YouTubeImportSheet extends StatefulWidget {
  const _YouTubeImportSheet({required this.controller});
  final AppController controller;

  @override
  State<_YouTubeImportSheet> createState() => _YouTubeImportSheetState();
}

class _YouTubeImportSheetState extends State<_YouTubeImportSheet> {
  final _input = TextEditingController();
  bool _fetching = false;
  bool _importing = false;
  bool _cancelled = false;
  int _processed = 0;
  int _total = 0;
  int? _added;
  String? _error;
  String _category = 'Happy';
  List<YouTubePlaylistTrack> _tracks = const [];
  Set<String> _duplicates = const {};
  Set<String> _selected = {};

  bool get _busy => _fetching || _importing;

  @override
  void dispose() {
    _cancelled = true;
    _input.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || _busy) return;
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      setState(() => _error = 'The clipboard is empty.');
      return;
    }
    _input.text = text;
    setState(() => _error = null);
  }

  Future<void> _fetch() async {
    if (_busy) return;
    final input = _input.text.trim();
    if (YouTubePlaylistService.parsePlaylistInput(input) == null) {
      setState(() => _error = 'Enter a valid YouTube playlist or Mix link.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _fetching = true;
      _error = null;
      _added = null;
      _tracks = const [];
    });
    try {
      final tracks = await YouTubePlaylistService.instance.fetchPlaylistTracks(
        input,
      );
      if (!mounted) return;
      final existing = await widget.controller.db.getAllSongs(
        includeRemoved: true,
      );
      if (!mounted) return;
      final duplicates = <String>{};
      final selection = <String>{};
      final seen = <Song>[...existing];
      for (final track in tracks) {
        if (YouTubePlaylistService.isDuplicateTrack(track, seen)) {
          duplicates.add(track.videoId);
        } else {
          selection.add(track.videoId);
          seen.add(
            Song.fromCatalogJson({
              'Title': track.title,
              'Artist': track.artist,
            }),
          );
        }
      }
      setState(() {
        _tracks = tracks;
        _duplicates = duplicates;
        _selected = selection;
        _fetching = false;
        if (tracks.isEmpty) _error = 'This playlist has no available tracks.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Couldn’t load this playlist. Check the link or your connection, then try again.';
        _fetching = false;
      });
    }
  }

  Future<void> _import() async {
    if (_busy || _selected.isEmpty) return;
    final selected = _tracks
        .where((track) => _selected.contains(track.videoId))
        .toList();
    setState(() {
      _importing = true;
      _cancelled = false;
      _processed = 0;
      _total = selected.length;
      _error = null;
    });
    try {
      final saved = await widget.controller.importYouTubeTracks(
        selected,
        _category,
        isCancelled: () => _cancelled,
        onProgress: (done, total) {
          if (mounted && !_cancelled) setState(() => _processed = done);
        },
      );
      if (!mounted) return;
      setState(() {
        _importing = false;
        if (!_cancelled) _added = saved;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _error = 'Couldn’t save the selected songs. Try importing again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final added = _added;
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final height = (MediaQuery.sizeOf(context).height * .78).clamp(
            0.0,
            bounds.maxHeight,
          );
          return SizedBox(
            height: height,
            child: SafeArea(
              top: false,
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Import a playlist',
                                  style: theme.titleLarge,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Close import',
                                icon: const Icon(Icons.close_rounded),
                                onPressed: _importing && _processed >= _total
                                    ? null
                                    : () => Navigator.pop(context),
                              ),
                            ],
                          ),
                          if (added == null) ...[
                            if (MediaQuery.sizeOf(context).height >= 680 &&
                                _tracks.isEmpty) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: SpotifyColors.accentSurface,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.playlist_add_rounded,
                                      size: 32,
                                      color: SpotifyColors.accent,
                                    ),
                                    const SizedBox(width: 14),
                                    const Expanded(
                                      child: Text(
                                        'Paste a YouTube playlist or Mix link, then choose the songs to save.',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            TextField(
                              controller: _input,
                              enabled: !_busy,
                              keyboardType: TextInputType.url,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _fetch(),
                              decoration: InputDecoration(
                                labelText: 'YouTube link',
                                prefixIcon: const Icon(Icons.link_rounded),
                                suffixIcon: IconButton(
                                  tooltip: 'Paste clipboard',
                                  onPressed: _busy ? null : _paste,
                                  icon: const Icon(Icons.content_paste_rounded),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _busy ? null : _fetch,
                                icon: const Icon(Icons.playlist_play_rounded),
                                label: Text(
                                  _fetching
                                      ? 'Loading playlist…'
                                      : 'Preview playlist',
                                ),
                              ),
                            ),
                          ],
                          if (_fetching)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: LinearProgressIndicator(
                                semanticsLabel: 'Loading playlist',
                              ),
                            ),
                          if (_error case final error?)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  error,
                                  style: theme.bodyMedium?.copyWith(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              ),
                            ),
                          if (added != null) ...[
                            const SizedBox(height: 8),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                Icons.check_circle_outline_rounded,
                                color: SpotifyColors.accent,
                              ),
                              title: Text(
                                added > 0
                                    ? '$added ${added == 1 ? 'track' : 'tracks'} added to $_category'
                                    : 'These tracks are already in your library',
                              ),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Done'),
                            ),
                          ] else if (_tracks.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              '${_tracks.length} tracks · ${_duplicates.length} duplicates',
                              style: theme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final category in kCategories)
                                  ChoiceChip(
                                    label: Text(category),
                                    selected: _category == category,
                                    onSelected: _busy
                                        ? null
                                        : (_) => setState(
                                            () => _category = category,
                                          ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (_importing) ...[
                              LinearProgressIndicator(
                                value: _total == 0 ? null : _processed / _total,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _cancelled
                                    ? 'Cancelling import…'
                                    : 'Preparing $_processed of $_total tracks',
                              ),
                              TextButton(
                                onPressed: _cancelled || _processed >= _total
                                    ? null
                                    : () => setState(() => _cancelled = true),
                                child: const Text('Cancel import'),
                              ),
                            ] else
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.tonalIcon(
                                  onPressed: _selected.isEmpty ? null : _import,
                                  icon: const Icon(Icons.playlist_add_rounded),
                                  label: Text(
                                    'Add ${_selected.length} to $_category',
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (added == null)
                    SliverList.builder(
                      itemCount: _tracks.length,
                      itemBuilder: (_, index) {
                        final track = _tracks[index];
                        final duplicate = _duplicates.contains(track.videoId);
                        return CheckboxListTile(
                          value: _selected.contains(track.videoId),
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            track.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            duplicate
                                ? '${track.artist} · Duplicate'
                                : track.artist,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: duplicate || _busy
                              ? null
                              : (selected) => setState(() {
                                  if (selected == true) {
                                    _selected.add(track.videoId);
                                  } else {
                                    _selected.remove(track.videoId);
                                  }
                                }),
                        );
                      },
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
