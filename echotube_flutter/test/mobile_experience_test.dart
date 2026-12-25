import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:echotube_flutter/data/database_helper.dart';
import 'package:echotube_flutter/main.dart';
import 'package:echotube_flutter/screens/favorite_artists_screen.dart';
import 'package:echotube_flutter/screens/peaceful_music_screen.dart';
import 'package:echotube_flutter/screens/now_playing_screen.dart';
import 'package:echotube_flutter/widgets/card_stack.dart';
import 'package:echotube_flutter/widgets/welcome_experience.dart';
import 'package:echotube_flutter/models/song.dart';
import 'package:echotube_flutter/services/audio_dsp_service.dart';
import 'package:echotube_flutter/services/audio_player_service.dart';
import 'package:echotube_flutter/state/app_controller.dart';
import 'package:echotube_flutter/theme/spotify_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

final demoSongs = [
  for (final row in [
    ('Love Me Not', 'Ravyn Lenae', 'Lonely'),
    ('Dooron Dooron', 'Paresh Pahuja, Meghdeep Bose', 'Happy'),
    ('Night Drive', 'Marin Avenue', 'Enjoyment'),
    ('Golden Hour', 'Jules Bennett', 'Happy'),
    ('Slow Motion', 'Ira Lane', 'Lonely'),
    ('After Hours', 'The Midnight Club', 'Enjoyment'),
  ])
    Song(
      songKey: Song.computeKey(row.$1, row.$2),
      title: row.$1,
      artist: row.$2,
      mood: row.$3,
      genre: 'Pop',
      category: row.$3,
      createdAt: 1,
      isLiked: row.$3 == 'Lonely',
    ),
];

class PreviewHandler implements EchoTubeAudioHandler {
  final playbackChanges = StreamController<bool>.broadcast();
  @override
  final currentSongNotifier = ValueNotifier<Song?>(demoSongs.first);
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
  final queueNotifier = ValueNotifier<List<Song>>(demoSongs);
  @override
  AudioDspService get dsp => AudioDspService.instance;
  @override
  Stream<Duration> get positionStream =>
      Stream.value(const Duration(seconds: 38));
  @override
  Stream<Duration?> get durationStream =>
      Stream.value(const Duration(minutes: 3, seconds: 20));
  @override
  Stream<bool> get playingStream => playbackChanges.stream;
  bool playing = false;
  int playRequests = 0;
  int pauseRequests = 0;
  @override
  bool get isPlaying => playing;
  @override
  int sessionPlaysFor(String key) => 0;
  @override
  void cancelFadeOut() {}
  @override
  Future<void> play() async {
    playRequests++;
    playing = true;
    playbackChanges.add(true);
  }

  @override
  Future<void> pause() async {
    pauseRequests++;
    playing = false;
    playbackChanges.add(false);
  }

  @override
  Future<void> skipToNext({bool fromAutoplay = false}) async {}
  @override
  Future<void> skipToPrevious() async {}
  @override
  Future<void> setQuality(AudioQuality quality) async {
    qualityNotifier.value = quality;
  }

  @override
  void toggleShuffle() => isShuffleNotifier.value = !isShuffleNotifier.value;
  @override
  void toggleAutoplay() => isAutoplayNotifier.value = !isAutoplayNotifier.value;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class PreviewController extends AppController {
  PreviewController({bool dark = true, this.empty = false})
    : super(
        db: DatabaseHelper.instance,
        audioHandler: PreviewHandler(),
        initialDarkMode: dark,
      ) {
    if (empty) audioHandler.currentSongNotifier.value = null;
  }
  final bool empty;
  int selections = 0;
  String? playedMood;
  @override
  Future<void> playCategory(String category, {bool shuffle = false}) async {
    playedMood = category;
  }

  @override
  bool get isLoading => false;
  @override
  List<Song> get walkInStackSongs => songs;
  @override
  List<Song> get songs => empty ? const [] : demoSongs;
  @override
  List<Song> get likedSongs => songs.where((s) => s.isLiked).toList();
  @override
  List<Song> get downloadedSongs => const [];
  @override
  List<Song> songsForCategory(String category) =>
      songs.where((s) => s.category == category).toList();
  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    PlaybackSource source = PlaybackSource.library,
  }) async {
    selections++;
    audioHandler.currentSongNotifier.value = song;
  }
}

const captureDirectory = String.fromEnvironment('CAPTURE_DIR');
const uiFont = String.fromEnvironment('CAPTURE_FONT');
const iconFont = String.fromEnvironment('CAPTURE_ICONS');

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  if (captureDirectory.isEmpty) return;
  await tester.runAsync(
    () => precacheImage(
      const ResizeImage(AssetImage('assets/app_icon.png'), width: 128),
      key.currentContext!,
    ),
  );
  await tester.pump();
  await tester.runAsync(() async {
    final render =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory(captureDirectory);
    await directory.create(recursive: true);
    final file = File.fromUri(directory.absolute.uri.resolve('$name.png'));
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void viewport(WidgetTester tester, Size size, {double scale = 1}) {
  final iphone = [375.0, 390.0, 393.0, 430.0].contains(size.width);
  final density = ipadOrPhoneDensity(size.width);
  final landscape = size.width > size.height;
  tester.view.devicePixelRatio = density;
  tester.view.physicalSize = size * density;
  tester.view.padding = FakeViewPadding(
    top: (iphone ? 44 : 24) * density,
    bottom: (iphone ? 34 : 15) * density,
    left: landscape ? 24 * density : 0,
    right: landscape ? 24 * density : 0,
  );
  tester.platformDispatcher.textScaleFactorTestValue = scale;
}

double ipadOrPhoneDensity(double width) => switch (width) {
  393 || 430 => 3,
  375 || 390 || 768 => 2,
  _ => 1,
};

void main() {
  setUpAll(() async {
    for (final (family, path) in [
      ('Roboto', uiFont),
      ('MaterialIcons', iconFont),
    ]) {
      if (path.isEmpty) continue;
      final bytes = File(path).readAsBytesSync();
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  tearDown(() {
    final binding = TestWidgetsFlutterBinding.instance;
    binding.platformDispatcher.clearTextScaleFactorTestValue();
  });

  testWidgets(
    'home, tabs and full player fit phone, tablet and landscape sizes',
    (tester) async {
      addTearDown(tester.view.reset);
      final sizes = [
        const Size(320, 568),
        const Size(360, 800),
        const Size(375, 812),
        const Size(390, 844),
        const Size(393, 852),
        const Size(412, 915),
        const Size(430, 932),
        const Size(768, 1024),
        const Size(844, 390),
      ];
      for (final size in sizes) {
        for (final dark in [true, false]) {
          for (final scale in [1.0, 1.7]) {
            viewport(tester, size, scale: scale);
            final key = GlobalKey();
            final controller = PreviewController(dark: dark);
            await tester.pumpWidget(
              RepaintBoundary(
                key: key,
                child: EchoTubeApp(controller: controller),
              ),
            );
            await tester.pumpAndSettle();
            final variant =
                '${size.width.toInt()} x ${size.height.toInt()}, ${dark ? 'dark' : 'light'}, text $scale';
            expect(tester.takeException(), isNull, reason: 'Home $variant');
            if (size.width == 390 && scale == 1) {
              await capture(
                tester,
                key,
                dark ? 'after-home-dark' : 'after-home-light',
              );
            }

            await tester.tap(find.byTooltip('Search'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'Search $variant');
            if (size.width == 390 && dark && scale == 1) {
              await capture(tester, key, 'after-search');
            }

            await tester.tap(find.byTooltip('Library'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'Library $variant');
            if (size.width == 390 && dark && scale == 1) {
              await capture(tester, key, 'after-library');
            }

            await tester.tap(find.byKey(const ValueKey('expand-player')));
            await tester.pumpAndSettle();
            expect(find.byType(NowPlayingScreen), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'Now Playing $variant',
            );
            if (size.width == 390 && dark && scale == 1) {
              await capture(tester, key, 'after-player');
            }
            await tester.pumpWidget(const SizedBox.shrink());
          }
        }
      }
    },
  );

  testWidgets(
    'cold welcome fades out once, reports loading and can be skipped',
    (tester) async {
      addTearDown(tester.view.reset);
      viewport(tester, const Size(390, 844));
      final key = GlobalKey();
      final controller = PreviewController();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: EchoTubeApp(
            controller: controller,
            showWelcome: true,
            returning: true,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1780));
      expect(find.text('Welcome back'), findsOneWidget);
      await capture(tester, key, 'after-welcome');
      await tester.tap(find.text('Skip intro'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome back'), findsNothing);
      expect(find.text('Walk-In Stack'), findsOneWidget);
      expect((controller.audioHandler as PreviewHandler).playRequests, 0);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome back'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());

      final updated = ValueNotifier(false);
      addTearDown(updated.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: ValueListenableBuilder(
            valueListenable: updated,
            builder: (_, ready, _) => WelcomeExperience(
              ready: ready,
              returning: false,
              failed: false,
              onRetry: () {},
              child: const Text('Library available'),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Welcome to EchoTube'), findsOneWidget);
      expect(find.text('Opening your local library…'), findsOneWidget);
      updated.value = true;
      await tester.pumpAndSettle();
      expect(find.text('Opening your local library…'), findsNothing);
    },
  );

  testWidgets(
    'short drags spring back and browsing while paused stays silent',
    (tester) async {
      addTearDown(tester.view.reset);
      viewport(tester, const Size(390, 844));
      final controller = PreviewController();
      await tester.pumpWidget(EchoTubeApp(controller: controller));
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey('open-card:${demoSongs.first.songKey}'));
      expect(card, findsOneWidget);
      final gesture = await tester.startGesture(tester.getCenter(card));
      await gesture.moveBy(const Offset(-26, 0));
      await tester.pump(const Duration(milliseconds: 160));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);

      await tester.tap(find.byTooltip('Next card'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('open-card:${demoSongs[1].songKey}')),
        findsOneWidget,
      );
      expect(controller.selections, 0);

      final stack = tester.widget<SongCardStack>(find.byType(SongCardStack));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongCardStack(
              songs: stack.songs,
              currentSong: stack.currentSong,
              isPlaying: true,
              onPlaySong: stack.onPlaySong,
              onOpenSong: stack.onOpenSong,
              onTogglePlay: stack.onTogglePlay,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next card'));
      await tester.tap(find.byTooltip('Next card'));
      await tester.pumpAndSettle();
      expect(controller.selections, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Home and Search mood shortcuts play the selected mix', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    viewport(tester, const Size(390, 844));
    final controller = PreviewController();
    await tester.pumpWidget(EchoTubeApp(controller: controller));
    await tester.pumpAndSettle();
    expect(controller.playedMood, isNull);
    await tester.tap(find.text('Happy'));
    await tester.pumpAndSettle();
    expect(controller.playedMood, 'Happy');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lonely'));
    expect(controller.playedMood, 'Lonely');
    await tester.tap(find.byTooltip('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Liked'));
    await tester.pumpAndSettle();
    expect(find.text('2 songs'), findsOneWidget);
    expect(find.text('Dooron Dooron'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'player stats, queue, EQ and sleep controls fit small screens with large text',
    (tester) async {
      addTearDown(tester.view.reset);
      viewport(tester, const Size(320, 568), scale: 1.7);
      final controller = PreviewController();
      await tester.pumpWidget(EchoTubeApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expand-player')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stats'));
      await tester.pumpAndSettle();
      expect(find.text('Full Plays'), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final control in [
        (find.byIcon(Icons.bedtime_outlined), 'Smart Sleep Timer'),
        (find.byTooltip('Queue'), 'Up Next'),
        (find.byIcon(Icons.tune_rounded), 'Audio & Vocal Studio'),
      ]) {
        await tester.ensureVisible(control.$1);
        await tester.pumpAndSettle();
        await tester.tap(control.$1);
        await tester.pumpAndSettle();
        expect(find.text(control.$2), findsOneWidget);
        expect(tester.takeException(), isNull);
        Navigator.of(tester.element(find.text(control.$2))).pop();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('playlist sheet validates a malformed link and can be closed', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    viewport(tester, const Size(320, 568), scale: 1.7);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: EchoTubeApp(controller: PreviewController()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Import a playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview playlist'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a valid YouTube playlist or Mix link.'),
      findsOneWidget,
    );
    await capture(tester, key, 'after-import-small');
    await tester.tap(find.byTooltip('Close import'));
    await tester.pumpAndSettle();
    expect(find.text('Preview playlist'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'miniplayer keeps the selected track across tabs and app resume',
    (tester) async {
      addTearDown(tester.view.reset);
      viewport(tester, const Size(320, 568), scale: 1.7);
      final controller = PreviewController();
      final handler = controller.audioHandler as PreviewHandler;
      addTearDown(handler.playbackChanges.close);
      final song = demoSongs.first.copyWith(
        songKey: 'offline-layout-test::fixture',
        title: 'The very long track title written for a small player screen',
        artist: 'A long artist name, another credited performer, and a featured vocalist',
        localAudioPath: 'fixture-download.m4a',
      );
      handler.currentSongNotifier.value = song;
      await tester.pumpWidget(EchoTubeApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.text(song.title), findsOneWidget);
      for (var press = 0; press < 2; press++) {
        await tester.tap(find.byTooltip('Play'));
        await tester.pump(const Duration(milliseconds: 150));
        await tester.tap(find.byTooltip('Pause'));
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 160));
      await tester.tap(find.byTooltip('Library'));
      await tester.pump(const Duration(milliseconds: 260));
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(milliseconds: 160));
      expect(handler.playRequests, 3);
      expect(handler.pauseRequests, 2);
      expect(handler.currentSongNotifier.value, song);
      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('an empty library stays usable without a playback bar', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    viewport(tester, const Size(320, 568), scale: 1.7);
    await tester.pumpWidget(
      EchoTubeApp(controller: PreviewController(empty: true)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your Walk-In Stack is empty'), findsOneWidget);
    expect(find.byKey(const ValueKey('expand-player')), findsNothing);
    await tester.tap(find.byTooltip('Library'));
    await tester.pumpAndSettle();
    expect(find.text('No songs in this view yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'onboarding and the offline Peaceful Music catalog render on a phone',
    (tester) async {
      addTearDown(tester.view.reset);
      viewport(tester, const Size(390, 844), scale: 1.25);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildSpotifyTheme(),
            home: FavoriteArtistsScreen(
              library: demoSongs,
              initial: const ['Ravyn Lenae'],
              playOnSave: true,
              portraitLoader: (_) async => null,
              onSave: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Continue and play'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'after-onboarding');
      await tester.pumpWidget(const SizedBox.shrink());

      SharedPreferences.setMockInitialValues({});
      await http.runWithClient(() async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildSpotifyTheme(),
              home: PeacefulMusicScreen(onPlaybackOpened: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Showing the saved catalog'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await capture(tester, key, 'after-peaceful');
      }, () => MockClient((_) async => http.Response('', 503)));
    },
  );
}
