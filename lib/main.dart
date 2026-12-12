import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/audio/app_audio_handler.dart';
import 'core/audio/player_providers.dart';
import 'core/data/music_repository.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();
  // Player and playlist pages can also be opened directly from their URLs.
  GoRouter.optionURLReflectsImperativeAPIs = true;

  final prefs = await SharedPreferences.getInstance();
  final audioHandler = await initAppAudioHandler();

  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      audioHandlerProvider.overrideWithValue(audioHandler),
    ],
  );

  audioHandler.onTrackStarted = (track) {
    container.read(recentTracksProvider.notifier).recordPlay(track);
  };
  final repository = container.read(musicRepositoryProvider);
  audioHandler.resolveAudio = repository.resolveAudio;
  audioHandler.preloadAudio = repository.preloadAudio;

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SoundWaveApp(),
    ),
  );
}

class SoundWaveApp extends ConsumerWidget {
  const SoundWaveApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'SoundWave - Nghe nhạc trực tuyến',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      routerConfig: router,
    );
  }
}
