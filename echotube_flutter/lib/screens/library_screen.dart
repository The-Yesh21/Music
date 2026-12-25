import 'package:flutter/material.dart';

import '../models/song.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';
import '../widgets/album_art.dart';
import '../widgets/youtube_import_sheet.dart';

enum _LibraryFilter {
  all,
  newlyAdded,
  happy,
  lonely,
  enjoyment,
  liked,
  downloaded,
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final filtered = _filteredSongs();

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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Your library',
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${filtered.length} ${filtered.length == 1 ? 'song' : 'songs'}',
                              style: TextStyle(
                                color: SpotifyColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () =>
                            showYouTubeImportSheet(context, widget.controller),
                        icon: Icon(
                          Icons.playlist_add_rounded,
                          color: SpotifyColors.orangeAccent,
                        ),
                        tooltip: 'Import YouTube Playlist',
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
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: SpotifyColors.accentFill,
                          foregroundColor: SpotifyColors.onFill,
                        ),
                        onPressed: filtered.isEmpty
                            ? null
                            : () => widget.controller.playSongsList(
                                filtered,
                                shuffle: true,
                              ),
                        icon: const Icon(Icons.shuffle_rounded, size: 19),
                        label: const Text('Shuffle'),
                      ),
                      OutlinedButton.icon(
                        onPressed: filtered.isEmpty || _isBatchDownloading
                            ? null
                            : () => _downloadAll(filtered),
                        icon: _isBatchDownloading
                            ? const SizedBox.square(
                                dimension: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.download_for_offline_outlined,
                                size: 18,
                              ),
                        label: Text(
                          _isBatchDownloading ? 'Downloading…' : 'Download all',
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
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 50,
          height: 50,
          child: AlbumArt(url: song.imageUrl, accent: accent, decodeWidth: 144),
        ),
      ),
      title: Text(
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isCurrent
              ? SpotifyColors.spotifyGreen
              : SpotifyColors.textPrimary,
          fontWeight: FontWeight.w600,
          fontSize: 14.5,
        ),
      ),
      subtitle: Text(
        [
          song.artist,
          song.category,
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
                  color: SpotifyColors.spotifyGreen,
                ),
              ),
            )
          else if (MediaQuery.sizeOf(context).width >= 390)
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
                    ? SpotifyColors.spotifyGreen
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
                  ? SpotifyColors.spotifyGreen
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
              Icons.more_vert_rounded,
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
