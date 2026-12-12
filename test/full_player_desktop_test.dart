import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/audio/app_audio_handler.dart';
import 'package:listen_music_app/core/audio/player_providers.dart';
import 'package:listen_music_app/core/data/lyrics_service.dart';
import 'package:listen_music_app/core/data/music_repository.dart';
import 'package:listen_music_app/core/models/lyric_line.dart';
import 'package:listen_music_app/core/models/track.dart';
import 'package:listen_music_app/core/theme/dynamic_palette_provider.dart';
import 'package:listen_music_app/features/player/presentation/full_player_screen.dart';
import 'package:listen_music_app/features/player/presentation/player_lyrics_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _singleTrack = Track(
  id: 'sc_1',
  title: 'NGƯỜI DƯNG',
  artist: 'J97',
  album: 'Tam Thái Tử',
  coverUrl: '',
  audioUrl: '',
  duration: Duration(minutes: 3, seconds: 45),
  genre: MusicGenre.vPop,
  source: 'SoundCloud',
);

class _FakeHandler extends AppAudioHandler {
  @override
  Future<void> seek(Duration position) async {}
}

void main() {
  testWidgets(
    'FullPlayerScreen shows side-by-side lyrics panel directly on desktop (1280x800) without overflow',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final handler = (await tester.runAsync(() async => _FakeHandler()))!;
      addTearDown(handler.disposeHandler);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final positions = StreamController<PositionData>.broadcast();
      addTearDown(() => unawaited(positions.close()));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            sharedPreferencesProvider.overrideWithValue(prefs),
            dynamicPaletteProvider.overrideWith(
              (ref) async => DynamicPaletteColors.fallback,
            ),
            currentTrackProvider.overrideWith((ref) => Stream.value(_singleTrack)),
            isPlayingProvider.overrideWith((ref) => Stream.value(true)),
            trackLoadProvider.overrideWith(
              (ref) => Stream.value(TrackLoadState.ready),
            ),
            positionDataProvider.overrideWith((ref) => positions.stream),
            lyricsProvider.overrideWith(
              (ref, request) => const SongLyrics(
                synced: [
                  LyricLine(
                    timestamp: Duration(seconds: 5),
                    text: 'Câu hát đầu tiên của bài hát',
                  ),
                  LyricLine(
                    timestamp: Duration(seconds: 12),
                    text: 'Câu hát thứ hai đang phát',
                  ),
                ],
              ),
            ),
          ],
          child: const MaterialApp(home: FullPlayerScreen()),
        ),
      );
      positions.add(
        const PositionData(
          position: Duration(seconds: 13),
          bufferedPosition: Duration(seconds: 30),
          duration: Duration(minutes: 3, seconds: 45),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PlayerLyricsOrChaptersPanel), findsOneWidget);
      expect(find.text('Câu hát đầu tiên của bài hát'), findsOneWidget);
      expect(find.text('Câu hát thứ hai đang phát'), findsOneWidget);
      expect(find.text('-0.5s'), findsOneWidget);
      expect(find.text('+0.5s'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
