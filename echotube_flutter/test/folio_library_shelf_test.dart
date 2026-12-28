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
  final List<String> removedKeys = [];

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

  @override
  Future<void> removeSong(Song song) async {
    removedKeys.add(song.songKey);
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
  testWidgets('renders clean header without Folio wordmark, filters, and empty state', (
    tester,
  ) async {
    String selected = 'All';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSpotifyTheme(),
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
  });

  testWidgets('tapping a sleeve raises it and exposes quick actions', (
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

    // Front sleeve (index 0) is Track 1. First tap focuses & lifts it.
    await tester.tap(find.text('Track 1').first);
    await tester.pumpAndSettle();

    expect(find.byTooltip('Dismiss'), findsOneWidget);
    expect(playedSong, isNull);

    // Quick actions in the focused sleeve card work.
    await tester.tap(find.byTooltip('Unlike'));
    expect(likedSong?.songKey, songs.first.songKey);

    await tester.tap(find.byTooltip('Download'));
    expect(downloadedSong?.songKey, songs.first.songKey);

    // Second tap on the focused sleeve plays it.
    await tester.tap(find.text('Track 1').last);
    expect(playedSong?.songKey, songs.first.songKey);

    // Removing dismisses the card and invokes callback.
    await tester.tap(find.byTooltip('Remove from Library'));
    await tester.pumpAndSettle();
    expect(removedSong?.songKey, songs.first.songKey);
    expect(find.byTooltip('Dismiss'), findsNothing);
  });

  testWidgets('scrolls continuously through large libraries via horizontal drag', (
    tester,
  ) async {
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

    // Drag right across the shelf multiple times to pull older tracks into view.
    for (var s = 0; s < 8; s++) {
      await tester.dragFrom(
        const Offset(200, 420),
        const Offset(500, 0),
      );
      await tester.pumpAndSettle();
    }

    expect(find.text('1 / 40'), findsNothing);
    expect(find.text('40 / 40'), findsOneWidget);
    expect(find.text('Track 40'), findsOneWidget);

    // Drag back left toward the start.
    await tester.dragFrom(
      const Offset(500, 420),
      const Offset(-320, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('40 / 40'), findsNothing);
  });

  testWidgets('LibraryScreen toggles between Folio 3D view and List view', (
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
