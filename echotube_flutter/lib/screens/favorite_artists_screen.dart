import 'package:flutter/material.dart';

import '../models/song.dart';

class FavoriteArtistsScreen extends StatefulWidget {
  const FavoriteArtistsScreen({
    super.key,
    required this.library,
    required this.initial,
    required this.onSave,
  });

  final List<Song> library;
  final List<String> initial;
  final Future<void> Function(List<String>) onSave;

  @override
  State<FavoriteArtistsScreen> createState() => _FavoriteArtistsScreenState();
}

class _FavoriteArtistsScreenState extends State<FavoriteArtistsScreen> {
  late final selected = <String>{...widget.initial};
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
      await widget.onSave(selected.toList());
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
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Who do you love listening to?',
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'Choose your favorite artists. We will find new music for you.',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: search,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search or enter any artist',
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
              Expanded(
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 132,
                    mainAxisExtent: 138,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 12,
                  ),
                  itemCount: matches.length,
                  itemBuilder: (_, index) {
                    final name = matches[index];
                    final chosen = selected.contains(name);
                    return InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => setState(() {
                        if (!selected.remove(name)) selected.add(name);
                      }),
                      child: Column(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                width: 84,
                                height: 84,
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
                                child: const Icon(
                                  Icons.person_rounded,
                                  size: 44,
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
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: saving ? null : save,
                  child: Text(
                    selected.isEmpty
                        ? 'Skip for now'
                        : 'Continue · ${selected.length} selected',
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
