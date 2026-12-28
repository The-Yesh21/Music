import 'package:flutter/material.dart';

import '../models/song.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';
import '../widgets/album_art.dart';
import '../widgets/folio_library_shelf.dart';
import '../widgets/music_ui.dart';
import '../widgets/youtube_import_sheet.dart';

enum _LibraryFilter {
  all,
  liked,
  downloaded,
  newlyAdded,
  happy,
  lonely,
  enjoyment,
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  _LibraryFilter _selectedFilter = _LibraryFilter.all;
  bool _isBatchDownloading = false;
  bool _isFolioView = true;

  List<Song> _filteredSongs() {
    switch (_selectedFilter) {
      case _LibraryFilter.all:
        return widget.controller.songs;
      case _LibraryFilter.newlyAdded:
        return widget.controller.newlyAddedSongs;
      case _LibraryFilter.happy:
        return widget.controller.songsForCategory('Happy');
      case _LibraryFilter.lonely:
        return widget.controller.songsForCategory('Lonely');
      case _LibraryFilter.enjoyment:
        return widget.controller.songsForCategory('Enjoyment');
      case _LibraryFilter.liked:
        return widget.controller.likedSongs;
      case _LibraryFilter.downloaded:
        return widget.controller.downloadedSongs;
    }
  }

  String _filterLabel(_LibraryFilter filter) {
    switch (filter) {
      case _LibraryFilter.all:
        return 'All';
      case _LibraryFilter.newlyAdded:
        return 'Newly Added';
      case _LibraryFilter.happy:
        return 'Happy';
      case _LibraryFilter.lonely:
        return 'Lonely';
      case _LibraryFilter.enjoyment:
        return 'Enjoyment';
      case _LibraryFilter.liked:
        return 'Liked';
      case _LibraryFilter.downloaded:
        return 'Downloaded';
    }
  }

  Future<void> _downloadAll(List<Song> songs) async {
    final pending = songs.where((s) => !s.isDownloaded).toList();
    if (pending.isEmpty || _isBatchDownloading) return;

    setState(() => _isBatchDownloading = true);
    try {
      for (final song in pending) {
        if (!mounted) break;
        await widget.controller.downloadSong(song);
      }
    } finally {
      if (mounted) {
        setState(() => _isBatchDownloading = false);
      }
    }
  }

  _LibraryFilter _filterFromLabel(String label) {
    for (final filter in _LibraryFilter.values) {
      if (_filterLabel(filter) == label) return filter;
    }
    return _LibraryFilter.all;
  }

  Future<void> _removeSongWithUndo(BuildContext context, Song song) async {
    final messenger = ScaffoldMessenger.of(context);
    await widget.controller.removeSong(song);
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Removed "${song.title}" from your library'),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () => widget.controller.restoreSong(song),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final filtered = _filteredSongs();

        if (_isFolioView) {
          return FolioLibraryShelf(
            songs: filtered,
            filters: _LibraryFilter.values.map(_filterLabel).toList(),
            selectedFilter: _filterLabel(_selectedFilter),
            onSelectFilter: (label) =>
                setState(() => _selectedFilter = _filterFromLabel(label)),
            onPlaySong: (song, queue) =>
                widget.controller.playSong(song, queue: queue),
            onToggleLike: widget.controller.toggleLike,
            onDownloadSong: (song) {
              if (song.isDownloaded) {
                widget.controller.deleteDownload(song);
              } else {
                widget.controller.downloadSong(song);
              }
            },
            onRemoveSong: (song) => _removeSongWithUndo(context, song),
            onShuffle: () =>
                widget.controller.playSongsList(filtered, shuffle: true),
            onImportPlaylist: () =>
                showYouTubeImportSheet(context, widget.controller),
            onSwitchToList: () => setState(() => _isFolioView = false),
            currentSongKey:
                widget.controller.audioHandler.currentSongNotifier.value?.songKey,
            wordmark: 'Folio',
          );
        }

        return SafeArea(
          bottom: false,
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 9),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Your library',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                      RoundAction(
                        icon: Icons.view_carousel_rounded,
                        label: '3D Folio view',
                        onTap: () => setState(() => _isFolioView = true),
                      ),
                      const SizedBox(width: 8),
                      RoundAction(
                        icon: Icons.playlist_add_rounded,
                        label: 'Import YouTube Playlist',
                        onTap: () =>
                            showYouTubeImportSheet(context, widget.controller),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      for (final filter in _LibraryFilter.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: ChoiceChip(
                            label: Text(_filterLabel(filter)),
                            selected: _selectedFilter == filter,
                            showCheckmark: false,
                            onSelected: (_) =>
                                setState(() => _selectedFilter = filter),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${filtered.length} ${filtered.length == 1 ? 'song' : 'songs'}',
                          style: Theme.of(context).textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: _isBatchDownloading
                            ? 'Downloading…'
                            : 'Download all',
                        onPressed: filtered.isEmpty || _isBatchDownloading
                            ? null
                            : () => _downloadAll(filtered),
                        icon: _isBatchDownloading
                            ? const SizedBox.square(
                                dimension: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download_for_offline_outlined),
                      ),
                      const SizedBox(width: 6),
                      if (MediaQuery.textScalerOf(context).scale(15) > 20 &&
                          MediaQuery.sizeOf(context).width < 460)
                        IconButton.filled(
                          tooltip: 'Shuffle',
                          onPressed: filtered.isEmpty
                              ? null
                              : () => widget.controller.playSongsList(
                                  filtered,
                                  shuffle: true,
                                ),
                          icon: const Icon(Icons.shuffle_rounded),
                        )
                      else
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: SpotifyColors.accentFill,
                            foregroundColor: SpotifyColors.onFill,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                          ),
                          onPressed: filtered.isEmpty
                              ? null
                              : () => widget.controller.playSongsList(
                                  filtered,
                                  shuffle: true,
                                ),
                          icon: const Icon(Icons.shuffle_rounded, size: 19),
                          label: const Text(
                            'Shuffle',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (filtered.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      'No songs in this view yet',
                      style: TextStyle(color: SpotifyColors.textSecondary),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.only(bottom: 18),
                  sliver: SliverList.builder(
                    itemCount: filtered.length,
                    itemBuilder: (_, index) => _LibrarySongTile(
                      song: filtered[index],
                      queue: filtered,
                      controller: widget.controller,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _LibrarySongTile extends StatelessWidget {
  const _LibrarySongTile({
    required this.song,
    required this.queue,
    required this.controller,
  });

  final Song song;
  final List<Song> queue;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final accent = moodColor(song.category);
    final progress = controller.downloadProgress[song.songKey];
    final currentKey =
        controller.audioHandler.currentSongNotifier.value?.songKey;
    final isCurrent = currentKey == song.songKey;

    return ListTile(
      onTap: () => controller.playSong(song, queue: queue),
      contentPadding: const EdgeInsets.fromLTRB(20, 5, 8, 5),
      tileColor: isCurrent
          ? SpotifyColors.accentSurface.withValues(alpha: .55)
          : null,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 50,
          height: 50,
          child: AlbumArt(
            url: song.imageUrl,
            identity: song.songKey,
            accent: accent,
            decodeWidth: 144,
          ),
        ),
      ),
      title: Text(
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isCurrent ? SpotifyColors.accent : SpotifyColors.textPrimary,
          fontWeight: FontWeight.w600,
          fontSize: 16,
        ),
      ),
      subtitle: Text(
        [
          song.artist,
          if (song.isDownloaded) 'Offline',
          if (song.playCount > 0) '${song.playCount}×',
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: SpotifyColors.textSecondary),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (progress != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  value: progress > 0 ? progress : null,
                  strokeWidth: 2,
                  color: SpotifyColors.accent,
                ),
              ),
            )
          else if (MediaQuery.sizeOf(context).width >= 470)
            IconButton(
              onPressed: () {
                if (song.isDownloaded) {
                  controller.deleteDownload(song);
                } else {
                  controller.downloadSong(song);
                }
              },
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: EdgeInsets.zero,
              icon: Icon(
                song.isDownloaded
                    ? Icons.download_done_rounded
                    : Icons.download_for_offline_outlined,
                size: 20,
                color: song.isDownloaded
                    ? SpotifyColors.accent
                    : SpotifyColors.textSecondary,
              ),
              tooltip: song.isDownloaded ? 'Downloaded' : 'Download',
            ),
          IconButton(
            onPressed: () => controller.toggleLike(song),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            padding: EdgeInsets.zero,
            icon: Icon(
              song.isLiked ? Icons.favorite : Icons.favorite_border,
              size: 20,
              color: song.isLiked
                  ? SpotifyColors.accent
                  : SpotifyColors.textSecondary,
            ),
            tooltip: song.isLiked ? 'Unlike' : 'Like',
          ),
          if (MediaQuery.sizeOf(context).width >= 430)
            IconButton(
              onPressed: () => _removeFromLibrary(context),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.remove_circle_outline_rounded,
                size: 20,
                color: const Color(0xFFEF4444).withValues(alpha: 0.85),
              ),
              tooltip: 'Remove from Playlist',
            ),
          PopupMenuButton<String>(
            padding: EdgeInsets.zero,
            color: SpotifyColors.elevated,
            icon: Icon(
              Icons.more_horiz_rounded,
              color: SpotifyColors.textSecondary,
              size: 20,
            ),
            onSelected: (action) {
              switch (action) {
                case 'play_next':
                  controller.audioHandler.queueAsNext(song);
                case 'download':
                  if (song.isDownloaded) {
                    controller.deleteDownload(song);
                  } else {
                    controller.downloadSong(song);
                  }
                case 'remove':
                  _removeFromLibrary(context);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem<String>(
                value: 'play_next',
                child: Text('Play Next'),
              ),
              PopupMenuItem<String>(
                value: 'download',
                child: Text(
                  song.isDownloaded ? 'Remove Download' : 'Download Offline',
                ),
              ),
              const PopupMenuItem<String>(
                value: 'remove',
                child: Text('Remove from Library'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _removeFromLibrary(BuildContext context) async {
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
  }
}
