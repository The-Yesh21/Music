import 'package:flutter/material.dart';

import 'favorite_artists_screen.dart';

import '../data/database_helper.dart';
import '../models/song.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';
import '../ui/screens/recommendation_debug_screen.dart';
import '../ui/widgets/discovery_shelves_section.dart';
import '../widgets/album_art.dart';
import '../widgets/card_stack.dart';
import '../widgets/music_ui.dart';
import '../widgets/peaceful_music_card.dart';
import '../widgets/youtube_import_sheet.dart';
import 'artist_album_screen.dart';
import 'peaceful_music_screen.dart';
import 'now_playing_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.controller});

  final AppController controller;

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.isLoading) {
          return Center(
            child: CircularProgressIndicator(color: SpotifyColors.accent),
          );
        }

        final recentlyPlayed = controller.recentlyPlayed;
        final newlyAdded = controller.newlyAddedSongs;
        final walkInStack = controller.walkInStackSongs;
        final recommendedLib = controller.recommendedLibrary;
        final discoveryShelves = controller.discoveryShelves;
        final timePicks = controller.timeOfDayRecommendations;
        final dayPhase = controller.currentDayPhase;
        final shelfHeight =
            154 + MediaQuery.textScalerOf(context).scale(14) * 4.1;
        final discovered = controller.discoveredRecommendations;
        final emotionCollections = controller.emotionCollections;
        final topRotation = controller.mostPlayed.isNotEmpty
            ? controller.mostPlayed
            : controller.songs.take(12).toList();
        final tasteMixes = _buildTasteMixes();
        final artistAlbums = _buildArtistAlbums();

        return CustomScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: _HomeReveal(
                child: _HomeHeader(
                  controller: controller,
                  greeting: _greeting(),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: StreamBuilder<bool>(
                stream: controller.audioHandler.playingStream,
                initialData: controller.audioHandler.isPlaying,
                builder: (context, playSnap) {
                  return ValueListenableBuilder<Song?>(
                    valueListenable:
                        controller.audioHandler.currentSongNotifier,
                    builder: (context, currentSong, _) {
                      return _HomeReveal(
                        delay: .18,
                        child: SongCardStack(
                          songs: walkInStack,
                          currentSong: currentSong,
                          isPlaying: playSnap.data ?? false,
                          onPlaySong: (song, queue) =>
                              controller.playSong(song, queue: queue),
                          onOpenSong: (song, queue) =>
                              _openStackSong(context, song, queue),
                          onTogglePlay: () {
                            if (controller.audioHandler.isPlaying) {
                              controller.audioHandler.pause();
                            } else {
                              controller.audioHandler.play();
                            }
                          },
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            const SliverToBoxAdapter(
              child: _SectionHeader(title: 'Pick a mood'),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: (MediaQuery.sizeOf(context).width * .27)
                      .clamp(96.0, 142.0),
                ),
                delegate: SliverChildListDelegate([
                  for (final category in kCategories)
                    MoodTile(
                      title: category,
                      compact: true,
                      onTap: () =>
                          controller.playCategory(category, shuffle: true),
                    ),
                ]),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: PeacefulMusicCard(
                  animate: !controller.isBatterySaver,
                  onTap: () => Navigator.of(context).push(
                    PeacefulMusicScreen.route(
                      controller: controller,
                      reduceMotion:
                          controller.isBatterySaver ||
                          MediaQuery.disableAnimationsOf(context),
                      onPlaybackOpened: () {},
                    ),
                  ),
                ),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 24)),
            const SliverToBoxAdapter(
              child: _SectionHeader(title: 'Quick picks'),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height:
                    74 +
                    (MediaQuery.textScalerOf(context).scale(15) - 15).clamp(
                          0,
                          35,
                        ) *
                        2,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    for (final pick in [
                      (
                        'Liked songs',
                        Icons.favorite_rounded,
                        SpotifyColors.enjoyment,
                        controller.likedSongs,
                        () => controller.playLiked(shuffle: true),
                      ),
                      (
                        'Downloads',
                        Icons.download_done_rounded,
                        SpotifyColors.mint,
                        controller.downloadedSongs,
                        () => controller.playDownloaded(shuffle: true),
                      ),
                      (
                        'Most played',
                        Icons.local_fire_department_rounded,
                        SpotifyColors.happy,
                        topRotation,
                        () => controller.playSongsList(
                          topRotation,
                          shuffle: false,
                        ),
                      ),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: SizedBox(
                          width: 182,
                          child: _QuickPickTile(
                            title: pick.$1,
                            icon: pick.$2,
                            accent: pick.$3,
                            songs: pick.$4,
                            onTap: pick.$5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (timePicks.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(dayPhase.icon, color: dayPhase.color, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              dayPhase.title,
                              style: TextStyle(
                                color: SpotifyColors.textPrimary,
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        dayPhase.mentalAdvantage,
                        style: TextStyle(
                          color: SpotifyColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: shelfHeight,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: timePicks.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, index) {
                      final rec = timePicks[index];
                      return _TasteMixCard(
                        mix: _TasteMix(
                          title: rec.song.title,
                          subtitle: rec.reason,
                          accent: dayPhase.color,
                          imageUrl: rec.song.imageUrl,
                          songs: [rec.song],
                        ),
                        onTap: () => controller.playSong(
                          rec.song,
                          queue: timePicks.map((r) => r.song).toList(),
                          source: PlaybackSource.recommendation,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
            if (discoveryShelves.isNotEmpty)
              SliverToBoxAdapter(
                child: DiscoveryShelvesSection(
                  shelves: discoveryShelves,
                  onPlaySong: (song, queue) => controller.playSong(
                    song,
                    queue: queue,
                    source: PlaybackSource.recommendation,
                  ),
                ),
              ),
            if (recommendedLib.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
              const SliverToBoxAdapter(child: _SectionHeader(title: 'For you')),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: shelfHeight,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: recommendedLib.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, index) {
                      final rec = recommendedLib[index];
                      return _TasteMixCard(
                        mix: _TasteMix(
                          title: rec.song.title,
                          subtitle: rec.reason,
                          accent: moodColor(rec.song.category),
                          imageUrl: rec.song.imageUrl,
                          songs: [rec.song],
                        ),
                        onTap: () => controller.playSong(
                          rec.song,
                          queue: recommendedLib.map((r) => r.song).toList(),
                          source: PlaybackSource.recommendation,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
            if (discovered.isNotEmpty || controller.isDiscovering) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Discover',
                          style: TextStyle(
                            color: SpotifyColors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: controller.isDiscovering
                            ? null
                            : controller.refreshDiscovery,
                        icon: controller.isDiscovering
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: SpotifyColors.accent,
                                ),
                              )
                            : Icon(
                                Icons.refresh_rounded,
                                color: SpotifyColors.accent,
                              ),
                        tooltip: 'Refresh Discoveries',
                      ),
                    ],
                  ),
                ),
              ),
              if (discovered.isNotEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: shelfHeight,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      scrollDirection: Axis.horizontal,
                      itemCount: discovered.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 14),
                      itemBuilder: (_, index) {
                        final item = discovered[index];
                        final quality =
                            controller.audioHandler.qualityNotifier.value;
                        final queue = discovered
                            .map(
                              (d) => d.track.toSong(
                                d.suggestedCategory,
                                quality: quality,
                              ),
                            )
                            .toList();
                        final song = item.track.toSong(
                          item.suggestedCategory,
                          quality: quality,
                        );
                        return Stack(
                          children: [
                            _TasteMixCard(
                              mix: _TasteMix(
                                title: item.track.title,
                                subtitle: item.reason,
                                accent: moodColor(item.suggestedCategory),
                                imageUrl: item.track.imageUrl,
                                songs: [song],
                              ),
                              onTap: () => controller.playSong(
                                song,
                                queue: queue,
                                source: PlaybackSource.recommendation,
                              ),
                            ),
                            Positioned(
                              top: 6,
                              right: 6,
                              child: Material(
                                color: Colors.black.withValues(alpha: 0.7),
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () async {
                                    await controller.addSearchTrackToCategory(
                                      item.track,
                                      item.suggestedCategory,
                                    );
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Added "${item.track.title}" to ${item.suggestedCategory}',
                                          ),
                                        ),
                                      );
                                    }
                                    controller.refreshDiscovery();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(
                                      Icons.add_rounded,
                                      size: 18,
                                      color: SpotifyColors.accent,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
            ],
            if (emotionCollections.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
              const SliverToBoxAdapter(
                child: _SectionHeader(title: 'Your moods'),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: shelfHeight,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: emotionCollections.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, index) {
                      final col = emotionCollections[index];
                      final artistsText = col.topArtists.isNotEmpty
                          ? col.topArtists.join(', ')
                          : '${col.songs.length} tracks';
                      return _TasteMixCard(
                        mix: _TasteMix(
                          title: col.emotion.label,
                          subtitle: '${col.songs.length} songs • $artistsText',
                          accent: col.emotion.color,
                          imageUrl: col.songs
                              .map((s) => s.imageUrl)
                              .whereType<String>()
                              .where((u) => u.trim().isNotEmpty)
                              .firstOrNull,
                          songs: col.songs,
                        ),
                        onTap: () =>
                            controller.playSongsList(col.songs, shuffle: true),
                      );
                    },
                  ),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
            const SliverToBoxAdapter(
              child: _SectionHeader(title: 'Made For Your Taste'),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: shelfHeight,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  itemCount: tasteMixes.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (_, index) {
                    final mix = tasteMixes[index];
                    return _TasteMixCard(
                      mix: mix,
                      onTap: () =>
                          controller.playSongsList(mix.songs, shuffle: true),
                    );
                  },
                ),
              ),
            ),
            if (newlyAdded.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
              const SliverToBoxAdapter(
                child: _SectionHeader(title: 'Recently added'),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: shelfHeight - 10,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: newlyAdded.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, index) {
                      final song = newlyAdded[index];
                      return _SongShelfCard(
                        song: song,
                        onTap: () =>
                            controller.playSong(song, queue: newlyAdded),
                      );
                    },
                  ),
                ),
              ),
            ],
            if (artistAlbums.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
              const SliverToBoxAdapter(
                child: _SectionHeader(title: 'Artist mixes'),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: shelfHeight,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: artistAlbums.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, index) {
                      final album = artistAlbums[index];
                      return _ArtistAlbumCard(
                        album: album,
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => ArtistAlbumScreen(
                                artistName: album.artistName,
                                controller: controller,
                                localSongs: album.songs,
                                accent: album.accent,
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
            ],
            if (recentlyPlayed.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
              const SliverToBoxAdapter(
                child: _SectionHeader(title: 'Recently played'),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: shelfHeight - 10,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: recentlyPlayed.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, index) {
                      final song = recentlyPlayed[index];
                      return _SongShelfCard(
                        song: song,
                        onTap: () =>
                            controller.playSong(song, queue: recentlyPlayed),
                      );
                    },
                  ),
                ),
              ),
            ],
            if (topRotation.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
              const SliverToBoxAdapter(
                child: _SectionHeader(title: 'On repeat'),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: shelfHeight - 10,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: topRotation.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, index) {
                      final song = topRotation[index];
                      return _SongShelfCard(
                        song: song,
                        onTap: () =>
                            controller.playSong(song, queue: topRotation),
                      );
                    },
                  ),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        );
      },
    );
  }

  void _openStackSong(BuildContext context, Song song, List<Song> queue) {
    if (controller.audioHandler.currentSongNotifier.value?.songKey ==
        song.songKey) {
      openNowPlaying(
        context,
        controller,
        artworkTag: 'walk-in:${song.songKey}',
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox.square(
              dimension: 52,
              child: AlbumArt(
                url: song.imageUrl,
                identity: song.songKey,
                accent: moodColor(song.category),
                decodeWidth: 128,
              ),
            ),
          ),
          title: Text(song.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            song.artist,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton.filled(
            tooltip: 'Play ${song.title}',
            icon: const Icon(Icons.play_arrow_rounded),
            onPressed: () {
              Navigator.pop(sheet);
              controller.playSong(song, queue: queue);
            },
          ),
        ),
      ),
    );
  }

  List<_TasteMix> _buildTasteMixes() {
    final mixes = <_TasteMix>[];

    for (final cat in kCategories) {
      final catSongs = controller.songsForCategory(cat);
      if (catSongs.isEmpty) continue;
      final artists = catSongs
          .map((s) => s.artist)
          .where((a) => a.trim().isNotEmpty)
          .toSet()
          .take(3)
          .join(', ');
      mixes.add(
        _TasteMix(
          title: '$cat Mood Mix',
          subtitle: artists.isNotEmpty ? artists : '${catSongs.length} tracks',
          accent: moodColor(cat),
          imageUrl: catSongs.first.imageUrl,
          songs: catSongs,
        ),
      );
    }

    for (final artist in controller.topArtists.take(4)) {
      final artistSongs = controller.songs
          .where((s) => s.artist.toLowerCase().contains(artist.toLowerCase()))
          .toList();
      if (artistSongs.isEmpty) continue;
      final genres = controller.topGenres.take(2).join(' • ');
      mixes.add(
        _TasteMix(
          title: '$artist Mix',
          subtitle: genres.isNotEmpty
              ? '$artist • $genres'
              : '${artistSongs.length} tracks in library',
          accent: moodColor(artistSongs.first.category),
          imageUrl: artistSongs.first.imageUrl,
          songs: artistSongs,
        ),
      );
    }

    return mixes;
  }

  List<_ArtistAlbum> _buildArtistAlbums() {
    final orderedArtists = <String>[];
    final seen = <String>{};

    void addArtistsFrom(Iterable<Song> songs) {
      for (final song in songs) {
        for (final raw in song.artist.split(',')) {
          final name = raw.trim();
          if (name.isEmpty) continue;
          final lower = name.toLowerCase();
          if (seen.add(lower)) {
            orderedArtists.add(name);
          }
        }
      }
    }

    // Prioritize artists from the user's played and liked tracks first.
    addArtistsFrom(controller.mostPlayed);
    addArtistsFrom(controller.likedSongs);
    for (final artist in controller.topArtists) {
      final name = artist.trim();
      if (name.isNotEmpty && seen.add(name.toLowerCase())) {
        orderedArtists.add(name);
      }
    }

    final albums = <_ArtistAlbum>[];
    for (final artist in orderedArtists.take(10)) {
      final lower = artist.toLowerCase();
      final artistSongs = controller.songs
          .where((s) => s.artist.toLowerCase().contains(lower))
          .toList();
      if (artistSongs.isEmpty) continue;

      final imageUrl = artistSongs
          .map((s) => s.imageUrl)
          .whereType<String>()
          .where((u) => u.trim().isNotEmpty)
          .firstOrNull;

      albums.add(
        _ArtistAlbum(
          artistName: artist,
          accent: moodColor(artistSongs.first.category),
          imageUrl: imageUrl,
          songs: artistSongs,
        ),
      );
    }
    return albums;
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Text(title, style: Theme.of(context).textTheme.titleLarge),
    );
  }
}

class _HomeReveal extends StatelessWidget {
  const _HomeReveal({required this.child, this.delay = 0});
  final Widget child;
  final double delay;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      curve: Interval(delay, 1, curve: Curves.easeOutCubic),
      duration: const Duration(milliseconds: 370),
      child: child,
      builder: (_, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * 9),
          child: child,
        ),
      ),
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.controller, required this.greeting});
  final AppController controller;
  final String greeting;

  void _openTaste(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => FavoriteArtistsScreen(
          library: controller.songs,
          initial: controller.favoriteArtists,
          initialMoods: controller.favoriteMoods,
          onSave: (artists, moods) async {
            await controller.saveFavoriteArtists(artists, moods);
            if (routeContext.mounted) Navigator.pop(routeContext);
          },
        ),
      ),
    );
  }

  void _openTools(BuildContext pageContext) {
    var headerTapCount = 0;
    void openInspector(BuildContext ctx) {
      Navigator.pop(ctx);
      Navigator.of(pageContext).push(
        MaterialPageRoute<void>(
          builder: (_) => RecommendationDebugScreen(
            engine: controller.recommendationEngine,
            dayPhase: controller.currentDayPhase.name,
            currentSongKey:
                controller.audioHandler.currentSongNotifier.value?.songKey,
            audioAnalysisQueue: controller.audioAnalysisQueue,
          ),
        ),
      );
    }
    showModalBottomSheet<void>(
      context: pageContext,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => SafeArea(
          minimum: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    headerTapCount++;
                    if (headerTapCount >= 5) {
                      headerTapCount = 0;
                      openInspector(sheet);
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(
                        'Listening settings',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Audio quality',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                ValueListenableBuilder<AudioQuality>(
                  valueListenable: controller.audioHandler.qualityNotifier,
                  builder: (_, quality, _) => Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final option in AudioQuality.values)
                        ChoiceChip(
                          label: Text(audioQualityLabel(option)),
                          selected: option == quality,
                          onSelected: (selected) {
                            if (selected) controller.setAudioQuality(option);
                          },
                        ),
                    ],
                  ),
                ),
                const Divider(height: 24),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.people_outline_rounded),
                  title: const Text('Favorite artists'),
                  onTap: () {
                    Navigator.pop(sheet);
                    _openTaste(pageContext);
                  },
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.dark_mode_outlined),
                  title: const Text('Dark appearance'),
                  value: controller.isDarkMode,
                  onChanged: (_) => controller.toggleTheme(),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: controller.isSyncing
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync_rounded),
                  title: Text(
                    controller.isSyncing ? 'Syncing library…' : 'Sync library',
                  ),
                  onTap: controller.isSyncing ? null : controller.syncNow,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.battery_saver_outlined),
                  title: const Text('Battery saver'),
                  onTap: () {
                    Navigator.pop(sheet);
                    controller.toggleBatterySaver();
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.insights_rounded),
                  title: const Text('Recommendation Inspector'),
                  subtitle: const Text(
                    '7-day health, live weights & why this song',
                  ),
                  onTap: () => openInspector(sheet),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      minimum: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: EchoWordmark()),
              RoundAction(
                icon: Icons.playlist_add_rounded,
                label: 'Import a playlist',
                onTap: () => showYouTubeImportSheet(context, controller),
              ),
              const SizedBox(width: 8),
              RoundAction(
                icon: Icons.tune_rounded,
                label: 'Listening settings',
                onTap: () => _openTools(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(greeting, style: Theme.of(context).textTheme.headlineSmall),
        ],
      ),
    );
  }
}

class _QuickPickTile extends StatelessWidget {
  const _QuickPickTile({
    required this.title,
    required this.accent,
    required this.icon,
    required this.songs,
    required this.onTap,
  });

  final String title;
  final Color accent;
  final IconData icon;
  final List<Song> songs;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final art = songs
        .where((song) => song.imageUrl?.isNotEmpty == true)
        .firstOrNull
        ?.imageUrl;
    return LayoutBuilder(
      builder: (context, bounds) {
        final thumb = bounds.maxWidth < 150 ? 39.0 : 48.0;
        final showCount =
            bounds.maxWidth > 150 ||
            MediaQuery.textScalerOf(context).scale(14) < 18;
        return Material(
          color: ambientSurface(
            accent,
            SpotifyColors.surface,
            strength: SpotifyColors.isDark ? .12 : .08,
          ),
          borderRadius: BorderRadius.circular(15),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: songs.isEmpty ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox.square(
                      dimension: thumb,
                      child: art != null
                          ? AlbumArt(url: art, accent: accent, decodeWidth: 160)
                          : DecoratedBox(
                              decoration: BoxDecoration(
                                color: ambientSurface(
                                  accent,
                                  SpotifyColors.elevated,
                                  strength: .30,
                                ),
                              ),
                              child: Icon(
                                icon,
                                size: 22,
                                color: SpotifyColors.textPrimary,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                height: 1.1,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (showCount)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              '${songs.length} ${songs.length == 1 ? 'track' : 'tracks'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: SpotifyColors.textSecondary,
                                  ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TasteMix {
  const _TasteMix({
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.imageUrl,
    required this.songs,
  });

  final String title;
  final String subtitle;
  final Color accent;
  final String? imageUrl;
  final List<Song> songs;
}

class _TasteMixCard extends StatelessWidget {
  const _TasteMixCard({required this.mix, required this.onTap});

  final _TasteMix mix;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _ShelfTile(
    title: mix.title,
    identity: mix.songs.length == 1 ? mix.songs.first.songKey : mix.title,
    detail: mix.subtitle,
    artwork: mix.imageUrl,
    accent: mix.accent,
    onTap: onTap,
  );
}

class _SongShelfCard extends StatelessWidget {
  const _SongShelfCard({required this.song, required this.onTap});

  final Song song;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _ShelfTile(
    title: song.title,
    identity: song.songKey,
    detail: song.artist,
    artwork: song.imageUrl,
    accent: moodColor(song.category),
    size: 136,
    onTap: onTap,
  );
}

class _ArtistAlbum {
  const _ArtistAlbum({
    required this.artistName,
    required this.accent,
    required this.imageUrl,
    required this.songs,
  });

  final String artistName;
  final Color accent;
  final String? imageUrl;
  final List<Song> songs;
}

class _ArtistAlbumCard extends StatelessWidget {
  const _ArtistAlbumCard({required this.album, required this.onTap});
  final _ArtistAlbum album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _ShelfTile(
    title: album.artistName,
    detail:
        '${album.songs.length} saved ${album.songs.length == 1 ? 'track' : 'tracks'}',
    artwork: album.imageUrl,
    accent: album.accent,
    onTap: onTap,
  );
}

class _ShelfTile extends StatelessWidget {
  const _ShelfTile({
    required this.title,
    required this.detail,
    required this.artwork,
    required this.accent,
    required this.onTap,
    this.size = 146,
    this.identity,
  });

  final String title;
  final String detail;
  final String? artwork;
  final Color accent;
  final VoidCallback onTap;
  final double size;
  final String? identity;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SizedBox(
      width: size,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox.square(
                  dimension: size,
                  child: AlbumArt(
                    url: artwork,
                    identity: identity ?? title,
                    accent: accent,
                    decodeWidth: 360,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Expanded(
                child: Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(
                    color: SpotifyColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
