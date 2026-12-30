import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/database_helper.dart';
import 'screens/home_screen.dart';
import 'screens/favorite_artists_screen.dart';
import 'screens/library_screen.dart';
import 'screens/now_playing_screen.dart';
import 'screens/search_screen.dart';
import 'services/audio_player_service.dart';
import 'services/jiosaavn_service.dart';
import 'state/app_controller.dart';
import 'theme/spotify_theme.dart';
import 'widgets/echo_dock.dart';
import 'widgets/mini_player.dart';
import 'widgets/splash_loader.dart';
import 'widgets/welcome_experience.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize SharedPreferences early
  final preferences = SharedPreferences.getInstance()
      .then<SharedPreferences?>(
        (prefs) => prefs,
        onError: (Object _, StackTrace _) => null,
      )
      .timeout(const Duration(seconds: 3), onTimeout: () => null);

  final audioHandler = await AudioService.init(
    builder: () =>
        EchoTubeAudioHandler(DatabaseHelper.instance, JioSaavnService.instance),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.echotube.channel.audio',
      androidNotificationChannelName: 'EchoTube Playback',
      androidNotificationIcon: 'mipmap/ic_launcher',
      notificationColor: SpotifyColors.mint,
      artDownscaleWidth: 512,
      artDownscaleHeight: 512,
      fastForwardInterval: Duration(seconds: 10),
      rewindInterval: Duration(seconds: 10),
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: false,
      androidShowNotificationBadge: true,
    ),
  );

  final prefs = await preferences;
  final controller = AppController(
    db: DatabaseHelper.instance,
    audioHandler: audioHandler,
    initialDarkMode:
        prefs?.getBool(AppController.darkModePreferenceKey) ?? true,
  );

  runApp(
    SplashLoader(
      onProgress: controller.init,
      child: EchoTubeApp(
        controller: controller,
        showWelcome: true,
        returning: prefs?.getBool('taste_onboarding_v2') ?? false,
      ),
    ),
  );

  // Dispose audio handler when app exits
  WidgetsBinding.instance.addObserver(_AppLifecycleObserver(
    onDetach: () => unawaited(audioHandler.dispose()),
  ));
}

class _AppLifecycleObserver extends WidgetsBindingObserver {
  _AppLifecycleObserver({required this.onDetach});
  final VoidCallback onDetach;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      onDetach();
    }
  }
}

class EchoTubeApp extends StatelessWidget {
  const EchoTubeApp({
    super.key,
    required this.controller,
    this.showWelcome = false,
    this.returning = false,
  });

  final AppController controller;
  final bool showWelcome;
  final bool returning;

  @override
  Widget build(BuildContext context) {
    // Only rebuild MaterialApp when Light/Dark theme actually changes.
    return ValueListenableBuilder<bool>(
      valueListenable: controller.themeNotifier,
      builder: (context, isDark, _) {
        return MaterialApp(
          title: 'EchoTube',
          debugShowCheckedModeBanner: false,
          theme: buildSpotifyTheme(isDark: isDark),
          themeAnimationDuration:
              WidgetsBinding
                  .instance
                  .platformDispatcher
                  .accessibilityFeatures
                  .disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 280),
          home: showWelcome
              ? ListenableBuilder(
                  listenable: controller,
                  child: _EchoTubeShell(controller: controller),
                  builder: (_, shell) => WelcomeExperience(
                    ready: !controller.isLoading && !controller.startupFailed,
                    returning: returning,
                    failed: controller.startupFailed,
                    onRetry: () => unawaited(controller.init()),
                    child: shell!,
                  ),
                )
              : _EchoTubeShell(controller: controller),
        );
      },
    );
  }
}

class _EchoTubeShell extends StatefulWidget {
  const _EchoTubeShell({required this.controller});

  final AppController controller;

  @override
  State<_EchoTubeShell> createState() => _EchoTubeShellState();
}

class _EchoTubeShellState extends State<_EchoTubeShell> {
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.audioHandler.errorNotifier.addListener(_onAudioError);
  }

  @override
  void dispose() {
    widget.controller.audioHandler.errorNotifier.removeListener(_onAudioError);
    super.dispose();
  }

  void _onAudioError() {
    final message = widget.controller.audioHandler.errorNotifier.value;
    if (message == null || message.trim().isEmpty || !mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      HomeScreen(controller: widget.controller),
      SearchScreen(controller: widget.controller),
      LibraryScreen(controller: widget.controller),
    ];

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (!widget.controller.isLoading &&
            widget.controller.needsArtistSetup) {
          return FavoriteArtistsScreen(
            library: widget.controller.songs,
            initial: widget.controller.favoriteArtists,
            initialMoods: widget.controller.favoriteMoods,
            onSave: widget.controller.saveFavoriteArtists,
            playOnSave: true,
          );
        }
        return Stack(
          children: [
            Scaffold(
              body: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: IndexedStack(
                    index: _currentIndex,
                    children: [
                      for (final (index, page) in pages.indexed)
                        TickerMode(
                          enabled: index == _currentIndex,
                          child: page,
                        ),
                    ],
                  ),
                ),
              ),
              bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
                  ? null
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MiniPlayer(controller: widget.controller),
                        EchoDock(
                          items: [
                            EchoDockItem(
                              icon: Icons.home_outlined,
                              activeIcon: Icons.home_rounded,
                              label: 'Home',
                              isActive: _currentIndex == 0,
                              onTap: () => setState(() => _currentIndex = 0),
                            ),
                            EchoDockItem(
                              icon: Icons.search_rounded,
                              activeIcon: Icons.search_rounded,
                              label: 'Search',
                              isActive: _currentIndex == 1,
                              onTap: () => setState(() => _currentIndex = 1),
                            ),
                            EchoDockItem(
                              icon: Icons.library_music_outlined,
                              activeIcon: Icons.library_music_rounded,
                              label: 'Library',
                              isActive: _currentIndex == 2,
                              badge:
                                  widget.controller.downloadedSongs.isNotEmpty
                                  ? '${widget.controller.downloadedSongs.length}'
                                  : null,
                              onTap: () => setState(() => _currentIndex = 2),
                            ),
                          ],
                          trailingItem: EchoDockItem(
                            icon: Icons.shuffle_rounded,
                            activeIcon: Icons.shuffle_rounded,
                            label: 'Shuffle',
                            onTap: () => widget.controller.playSongsList(
                              widget.controller.walkInStackSongs,
                              shuffle: true,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            if (widget.controller.isBatterySaver)
              BatterySaverOverlay(onWake: widget.controller.toggleBatterySaver),
          ],
        );
      },
    );
  }
}