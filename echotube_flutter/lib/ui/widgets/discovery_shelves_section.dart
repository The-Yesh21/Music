import 'package:flutter/material.dart';

import '../../models/song.dart';
import '../../recommendation/models/recommendation_models.dart';
import '../../theme/spotify_theme.dart';
import '../../widgets/album_art.dart';

/// Spotify-style horizontal discovery shelves rendered on the Home screen.
class DiscoveryShelvesSection extends StatelessWidget {
  const DiscoveryShelvesSection({
    super.key,
    required this.shelves,
    required this.onPlaySong,
  });

  final List<DiscoveryShelf> shelves;
  final void Function(Song song, List<Song> queue) onPlaySong;

  @override
  Widget build(BuildContext context) {
    final nonEmpty = shelves.where((s) => s.songs.isNotEmpty).toList();
    if (nonEmpty.isEmpty) return const SizedBox.shrink();

    final text = Theme.of(context).textTheme;
    final shelfHeight = 166 + MediaQuery.textScalerOf(context).scale(13) * 3.8;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final shelf in nonEmpty) ...[
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shelf.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        shelf.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: SpotifyColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: SpotifyColors.elevated,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    shelf.reasonTag,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: SpotifyColors.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: shelfHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: shelf.songs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final candidate = shelf.songs[index];
                final queue = shelf.songs.map((c) => c.song).toList();
                return _DiscoveryShelfCard(
                  candidate: candidate,
                  onTap: () => onPlaySong(candidate.song, queue),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _DiscoveryShelfCard extends StatelessWidget {
  const _DiscoveryShelfCard({
    required this.candidate,
    required this.onTap,
  });

  final ScoredCandidate candidate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final song = candidate.song;
    final text = Theme.of(context).textTheme;
    final subtitle = candidate.explanation.isNotEmpty
        ? candidate.explanation
        : song.artist;

    return SizedBox(
      width: 140,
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
                  dimension: 140,
                  child: AlbumArt(
                    url: song.imageUrl,
                    identity: song.songKey,
                    accent: moodColor(song.category),
                    decodeWidth: 360,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(
                    color: SpotifyColors.textSecondary,
                    height: 1.25,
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
