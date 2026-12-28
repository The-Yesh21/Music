import 'package:echotube_flutter/data/database_helper.dart';
import 'package:echotube_flutter/models/song.dart';
import 'package:echotube_flutter/screens/library_screen.dart';
import 'package:echotube_flutter/services/audio_dsp_service.dart';
import 'package:echotube_flutter/services/audio_player_service.dart';
import 'package:echotube_flutter/state/app_controller.dart';
import 'package:echotube_flutter/theme/spotify_theme.dart';
import 'package:echotube_flutter/widgets/folio_library_shelf.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAudioHandler implements EchoTubeAudioHandler {
  @override
  final currentSongNotifier = ValueNotifier<Song?>(null);
  @override
  final errorNotifier = ValueNotifier<String?>(null);
  @override
  final isResolvingNotifier = ValueNotifier(false);
  @override
  final isShuffleNotifier = ValueNotifier(false);
  @override
  final isAutoplayNotifier = ValueNotifier(true);
  @override
  final qualityNotifier = ValueNotifier(AudioQuality.high);
  @override
  final historyRevision = ValueNotifier(0);
  @override
  final queueNotifier = ValueNotifier<List<Song>>(const []);
  @override
  AudioDspService get dsp => AudioDspService.instance;
  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();
  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();
  @override
  Stream<Duration?> get durationStream => const Stream<Duration?>.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubController extends AppController {
  _StubController(this._songs)
    : super(
        db: DatabaseHelper.instance,
        audioHandler: _StubAudioHandler(),
        initialDarkMode: true,
      );

  final List<Song> _songs;

  @override
  bool get isLoading => false;
  @override
  List<Song> get songs => _songs;
  @override
  List<Song> get newlyAddedSongs => _songs;
  @override
  List<Song> get likedSongs => _songs.where((s) => s.isLiked).toList();
  @override
  List<Song> get downloadedSongs => _songs.where((s) => s.isDownloaded).toList();
  @override
  List<Song> songsForCategory(String category) =>
      _songs.where((s) => s.category == category).toList();
  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    PlaybackSource source = PlaybackSource.library,
  }) async {
    audioHandler.currentSongNotifier.value = song;
  }
}

List<Song> _makeSongs(int count) {
  const categories = ['Happy', 'Lonely', 'Enjoyment'];
  return [
    for (var i = 0; i < count; i++)
      Song(
        songKey: Song.computeKey('Track ${i + 1}', 'Artist ${i + 1}'),
        title: 'Track ${i + 1}',
        artist: 'Artist ${i + 1}',
        mood: categories[i % categories.length],
        genre: 'Pop',
        category: categories[i % categories.length],
        createdAt: i + 1,
        isLiked: i.isEven,
      ),
  ];
}

void main() {
  testWidgets(
    'renders clean theme-matched header, filter chips, and empty state',
    (tester) async {
      String selected = 'All';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSpotifyTheme(isDark: false),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => FolioLibraryShelf(
                songs: const [],
                filters: const ['All', 'Liked', 'Happy'],
                selectedFilter: selected,
                onSelectFilter: (label) => setState(() => selected = label),
                onPlaySong: (_, _) {},
                onToggleLike: (_) {},
                onDownloadSong: (_) {},
                onRemoveSong: (_) {},
                onShuffle: () {},
                onImportPlaylist: () {},
                onSwitchToList: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Folio'), findsNothing);
      expect(find.text('Your library'), findsOneWidget);
      expect(find.text('No songs in this view yet'), findsOneWidget);
      await tester.tap(find.text('Liked'));
      await tester.pumpAndSettle();
      expect(selected, 'Liked');
    },
  );

  testWidgets('Spotlight card exposes active track actions and play works', (
    tester,
  ) async {
    final songs = _makeSongs(4);
    Song? playedSong;
    Song? likedSong;
    Song? downloadedSong;
    Song? removedSong;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildSpotifyTheme(),
        home: Scaffold(
          body: FolioLibraryShelf(
            songs: songs,
            filters: const ['All', 'Liked'],
            selectedFilter: 'All',
            onSelectFilter: (_) {},
            onPlaySong: (song, _) => playedSong = song,
            onToggleLike: (song) => likedSong = song,
            onDownloadSong: (song) => downloadedSong = song,
            onRemoveSong: (song) => removedSong = song,
            onShuffle: () {},
            onImportPlaylist: () {},
            onSwitchToList: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Spotlight shows the active track immediately with zero overlapping card.
    expect(find.text('Track 1'), findsOneWidget);
    expect(find.text('Artist 1'), findsOneWidget);

    await tester.tap(find.byTooltip('Unlike'));
    expect(likedSong?.songKey, songs.first.songKey);

    await tester.tap(find.byTooltip('Download'));
    expect(downloadedSong?.songKey, songs.first.songKey);

    await tester.tap(find.text('Play'));
    expect(playedSong?.songKey, songs.first.songKey);

    await tester.tap(find.byTooltip('Remove from Library'));
    expect(removedSong?.songKey, songs.first.songKey);
  });

  testWidgets(
    'scrolls continuously through large libraries and updates Spotlight',
    (tester) async {
      final songs = _makeSongs(40);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildSpotifyTheme(),
          home: Scaffold(
            body: FolioLibraryShelf(
              songs: songs,
              filters: const ['All'],
              selectedFilter: 'All',
              onSelectFilter: (_) {},
              onPlaySong: (_, _) {},
              onToggleLike: (_) {},
              onDownloadSong: (_) {},
              onRemoveSong: (_) {},
              onShuffle: () {},
              onImportPlaylist: () {},
              onSwitchToList: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 / 40'), findsOneWidget);
      expect(find.text('Track 1'), findsOneWidget);
      expect(find.text('Track 40'), findsNothing);

      // Drag right across the shelf stage to scroll to the end of the library.
      for (var s = 0; s < 10; s++) {
        await tester.dragFrom(
          const Offset(260, 420),
          const Offset(500, 0),
        );
        await tester.pumpAndSettle();
      }

      expect(find.text('40 / 40'), findsOneWidget);
      expect(find.text('Track 40'), findsOneWidget);

      // Tapping an off-center visible sleeve glides it into the Spotlight.
      final targetSleeve = find.byKey(
        ValueKey('folio-sleeve-${songs[38].songKey}'),
      );
      expect(targetSleeve, findsOneWidget);
      await tester.tap(targetSleeve);
      await tester.pumpAndSettle();
      expect(find.text('39 / 40'), findsOneWidget);
      expect(find.text('Track 39'), findsOneWidget);
    },
  );

  testWidgets('LibraryScreen toggles between 3D shelf and List view', (
    tester,
  ) async {
    final controller = _StubController(_makeSongs(3));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildSpotifyTheme(),
        home: Scaffold(body: LibraryScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FolioLibraryShelf), findsOneWidget);
    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();

    expect(find.byType(FolioLibraryShelf), findsNothing);
    expect(find.text('Your library'), findsOneWidget);

    await tester.tap(find.byTooltip('3D Folio view'));
    await tester.pumpAndSettle();
    expect(find.byType(FolioLibraryShelf), findsOneWidget);
  });
}
