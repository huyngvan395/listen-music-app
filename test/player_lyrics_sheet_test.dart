import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/audio/app_audio_handler.dart';
import 'package:listen_music_app/core/audio/player_providers.dart';
import 'package:listen_music_app/core/data/lyrics_service.dart';
import 'package:listen_music_app/core/models/lyric_line.dart';
import 'package:listen_music_app/core/models/track.dart';
import 'package:listen_music_app/features/player/presentation/player_lyrics_sheet.dart';

const _mix = Track(
  id: 'soundcloud_mix',
  title: 'Nonstop',
  artist: 'DJ',
  album: 'Single',
  coverUrl: '',
  audioUrl: '',
  duration: Duration(hours: 2),
  genre: MusicGenre.edm,
  source: 'SoundCloud',
);

class _SeekHandler extends AppAudioHandler {
  final seeks = <Duration>[];

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
  }
}

PositionData _at(Duration position) => PositionData(
  position: position,
  bufferedPosition: position,
  duration: _mix.duration,
);

void main() {
  testWidgets('tracklist and lyric lines seek on the mix timeline', (
    tester,
  ) async {
    final handler = (await tester.runAsync(() async => _SeekHandler()))!;
    final positions = StreamController<PositionData>();
    addTearDown(handler.disposeHandler);
    addTearDown(() => unawaited(positions.close()));
    final requested = <String>{};
    const firstStart = Duration(seconds: 15);
    const secondStart = Duration(hours: 1, minutes: 6, seconds: 41);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          currentTrackProvider.overrideWith(
            (ref) => Stream.value(
              _mix.copyWith(description: '[00:15] Bài một\n1:06:41 Bài hai'),
            ),
          ),
          trackLoadProvider.overrideWith(
            (ref) => Stream.value(TrackLoadState.ready),
          ),
          positionDataProvider.overrideWith((ref) => positions.stream),
          lyricsProvider.overrideWith((ref, request) {
            requested.add(request.title);
            return SongLyrics(
              synced: [
                LyricLine(
                  timestamp: const Duration(seconds: 7),
                  text: 'Lời ${request.title}',
                ),
              ],
            );
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: PlayerLyricsSheet())),
      ),
    );
    positions.add(_at(firstStart + const Duration(seconds: 8)));
    await tester.pumpAndSettle();

    expect(requested, {'Bài một'});
    await tester.tap(find.text('Lời Bài một'));
    expect(handler.seeks.last, const Duration(seconds: 22));

    await tester.tap(find.text('Tracklist'));
    await tester.pumpAndSettle();
    expect(find.text('1:06:41'), findsOneWidget);
    final trackRow = find.widgetWithText(ListTile, 'Bài hai');
    await tester.tap(trackRow);
    expect(handler.seeks.last, secondStart);
    positions.add(_at(secondStart));
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(trackRow).selected, isTrue);

    await tester.tap(find.text('Lời bài hát'));
    await tester.pumpAndSettle();
    expect(requested, {'Bài một', 'Bài hai'});
    await tester.tap(find.text('Lời Bài hai'));
    expect(handler.seeks.last, secondStart + const Duration(seconds: 7));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a mix without chapters shows its description without requesting lyrics',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentTrackProvider.overrideWith(
              (ref) =>
                  Stream.value(_mix.copyWith(description: 'Mô tả bản mix')),
            ),
            trackLoadProvider.overrideWith(
              (ref) => Stream.value(TrackLoadState.idle),
            ),
            lyricsProvider.overrideWith(
              (ref, request) => throw StateError('Unexpected lyrics request'),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: PlayerLyricsSheet())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Bản Mix / Nonstop không có lời đồng bộ'),
        findsOneWidget,
      );
      expect(find.text('Mô tả bản mix'), findsOneWidget);
      expect(find.text('Tracklist'), findsNothing);
    },
  );
}
