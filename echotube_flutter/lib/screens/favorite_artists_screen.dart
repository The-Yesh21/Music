import 'package:flutter/material.dart';

import '../models/song.dart';
import '../services/jiosaavn_service.dart';
import '../theme/spotify_theme.dart';
import '../widgets/music_ui.dart';

class FavoriteArtistsScreen extends StatefulWidget {
  const FavoriteArtistsScreen({
    super.key,
    required this.library,
    required this.initial,
    required this.onSave,
    this.initialMoods = const [],
    this.portraitLoader,
    this.playOnSave = false,
  });

  final List<Song> library;
  final List<String> initial;
  final List<String> initialMoods;
  final Future<String?> Function(String)? portraitLoader;
  final Future<void> Function(List<String>, List<String>) onSave;
  final bool playOnSave;

  @override
  State<FavoriteArtistsScreen> createState() => _FavoriteArtistsScreenState();
}

class _ArtistPortrait extends StatefulWidget {
  const _ArtistPortrait({
    super.key,
    required this.artist,
    required this.loader,
  });
  final String artist;
  final Future<String?> Function(String) loader;

  @override
  State<_ArtistPortrait> createState() => _ArtistPortraitState();
}

class _ArtistPortraitState extends State<_ArtistPortrait> {
  late final Future<String?> portrait = widget.loader(widget.artist);

  @override
  Widget build(BuildContext context) {
    final name = widget.artist;
    final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    final initials = parts
        .take(2)
        .map((part) => part.characters.first)
        .join()
        .toUpperCase();
    final accent = [
      SpotifyColors.happy,
      SpotifyColors.lonely,
      SpotifyColors.enjoyment,
      SpotifyColors.mint,
    ][name.runes.fold<int>(0, (a, b) => a + b) % 4];
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent, Color.lerp(accent, Colors.white, .48)!],
        ),
      ),
      child: Center(
        child: Text(
          initials,
          textScaler: TextScaler.noScaling,
          style: const TextStyle(
            fontSize: 24,
            letterSpacing: -1,
            fontWeight: FontWeight.w800,
            color: Color(0xFF171B30),
          ),
        ),
      ),
    );
    return ClipOval(
      child: FutureBuilder<String?>(
        future: portrait,
        builder: (_, snapshot) {
          final url = snapshot.data;
          if (url == null || url.isEmpty) {
            return fallback;
          }
          return Image.network(
            url,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback,
          );
        },
      ),
    );
  }
}

class _FavoriteArtistsScreenState extends State<FavoriteArtistsScreen> {
  late final selected = <String>{...widget.initial};
  late final moods = <String>{...widget.initialMoods};
  final search = TextEditingController();
  bool saving = false;
  String query = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() => saving = true);
    try {
      await widget.onSave(selected.toList(), moods.toList());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final artists = <String, String>{};
    for (final song in widget.library) {
      for (final raw in song.artist.split(',')) {
        final name = raw.trim();
        if (name.isNotEmpty && name.toLowerCase() != 'unknown artist') {
          artists.putIfAbsent(name.toLowerCase(), () => name);
        }
      }
    }
    for (final name in [
      ...selected,
      'Arijit Singh',
      'A.R. Rahman',
      'Shreya Ghoshal',
      'Anirudh Ravichander',
      'Pritam',
      'Atif Aslam',
      'Coldplay',
      'Taylor Swift',
      'The Weeknd',
      'Ed Sheeran',
      'Hans Zimmer',
      'Max Richter',
    ]) {
      artists.putIfAbsent(name.toLowerCase(), () => name);
    }
    final matches = artists.values
        .where((name) => name.toLowerCase().contains(query.toLowerCase()))
        .toList();
    if (query.isNotEmpty && !artists.containsKey(query.toLowerCase())) {
      matches.insert(0, query);
    }
    final text = Theme.of(context).textTheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
          ? null
          : SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: FilledButton(
                onPressed: saving ? null : save,
                child: Text(
                  saving
                      ? 'Saving…'
                      : selected.isEmpty && moods.isEmpty
                      ? 'Skip for now'
                      : widget.playOnSave
                      ? 'Continue and play'
                      : 'Save preferences',
                ),
              ),
            ),
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (Navigator.canPop(context))
                      IconButton(
                        tooltip: 'Back',
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(Icons.arrow_back_rounded),
                      )
                    else
                      const Padding(
                        padding: EdgeInsets.only(bottom: 20),
                        child: EchoWordmark(),
                      ),
                    Text('Find your sound', style: text.headlineSmall),
                    const SizedBox(height: 8),
                    Text(
                      'Pick the moods and artists you love.',
                      style: text.bodyLarge?.copyWith(
                        color: SpotifyColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final mood in [
                          ('Happy', 'Happy', Icons.wb_sunny_outlined),
                          ('Lonely', 'Calm', Icons.nights_stay_outlined),
                          ('Enjoyment', 'Energetic', Icons.bolt_rounded),
                        ])
                          FilterChip(
                            avatar: Icon(
                              mood.$3,
                              size: 18,
                              color: moods.contains(mood.$1)
                                  ? colors.onPrimary
                                  : colors.primary,
                            ),
                            label: Text(mood.$2),
                            selected: moods.contains(mood.$1),
                            onSelected: saving
                                ? null
                                : (value) => setState(() {
                                    if (value) {
                                      moods.add(mood.$1);
                                    } else {
                                      moods.remove(mood.$1);
                                    }
                                  }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: search,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search or add an artist',
                      ),
                      onChanged: (text) => setState(() => query = text.trim()),
                    ),
                    if (selected.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final name in selected)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: InputChip(
                                    label: Text(name),
                                    onDeleted: () =>
                                        setState(() => selected.remove(name)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 146,
                  mainAxisExtent:
                      124 + MediaQuery.textScalerOf(context).scale(13) * 1.65,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 12,
                ),
                itemCount: matches.length,
                itemBuilder: (_, index) {
                  final name = matches[index];
                  final chosen = selected.contains(name);
                  return Semantics(
                    button: true,
                    selected: chosen,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: saving
                          ? null
                          : () => setState(() {
                              if (!selected.remove(name)) selected.add(name);
                            }),
                      child: Column(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              AnimatedContainer(
                                duration: reduced
                                    ? Duration.zero
                                    : const Duration(milliseconds: 180),
                                width: 88,
                                height: 88,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: colors.surfaceContainerHighest,
                                  border: Border.all(
                                    color: chosen
                                        ? colors.primary
                                        : Colors.transparent,
                                    width: 3,
                                  ),
                                ),
                                child: _ArtistPortrait(
                                  key: ValueKey(name),
                                  artist: name,
                                  loader:
                                      widget.portraitLoader ??
                                      JioSaavnService.instance.artistPortrait,
                                ),
                              ),
                              if (chosen)
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: CircleAvatar(
                                    radius: 13,
                                    backgroundColor: colors.primary,
                                    child: Icon(
                                      Icons.check,
                                      size: 17,
                                      color: colors.onPrimary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            name,
                            style: text.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: chosen ? colors.primary : colors.onSurface,
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
