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
  testWidgets(
    'mix shows the current chapter and seeks without requesting lyrics',
    (tester) async {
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
              return null;
            }),
          ],
          child: const MaterialApp(home: Scaffold(body: PlayerLyricsSheet())),
        ),
      );
      positions.add(_at(firstStart + const Duration(seconds: 8)));
      await tester.pumpAndSettle();

      expect(requested, isEmpty);
      expect(find.text('Lời bài hát'), findsNothing);
      expect(find.text('Khúc 1/2'), findsOneWidget);
      expect(find.text('1:06:41'), findsOneWidget);
      final trackRow = find.widgetWithText(ListTile, 'Bài hai');
      await tester.tap(trackRow);
      expect(handler.seeks.last, secondStart);
      positions.add(_at(secondStart));
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(trackRow).selected, isTrue);

      expect(find.text('Khúc 2/2'), findsOneWidget);
      expect(requested, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
        find.text(
          'Bản Mix / Mashup này chưa có danh sách mốc bài hát từ tác giả',
        ),
        findsOneWidget,
      );
      expect(find.text('Mô tả bản mix'), findsOneWidget);
      expect(find.text('Tracklist'), findsNothing);
    },
  );

  testWidgets('a single track supports editing the title and searching again', (
    tester,
  ) async {
    final requests = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentTrackProvider.overrideWith(
            (ref) => Stream.value(
              _mix.copyWith(
                title: 'Tên SoundCloud',
                duration: const Duration(minutes: 4),
              ),
            ),
          ),
          trackLoadProvider.overrideWith(
            (ref) => Stream.value(TrackLoadState.idle),
          ),
          lyricsProvider.overrideWith((ref, request) {
            requests.add(request.title);
            return request.title == 'Tên đã sửa'
                ? const SongLyrics(plain: 'Lời đã tìm thấy')
                : null;
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: PlayerLyricsSheet())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sửa tên bài để tìm lời'), findsOneWidget);
    await tester.tap(find.text('Tìm lại lời'));
    await tester.pumpAndSettle();
    expect(requests, ['Tên SoundCloud', 'Tên SoundCloud']);
    await tester.enterText(find.byType(TextField), 'Tên đã sửa');
    await tester.tap(find.text('Tìm lại lời'));
    await tester.pumpAndSettle();
    expect(requests, ['Tên SoundCloud', 'Tên SoundCloud', 'Tên đã sửa']);
    expect(find.text('Lời đã tìm thấy'), findsOneWidget);
  });

  testWidgets('lyrics timed for another recording do not follow the music', (
    tester,
  ) async {
    final handler = (await tester.runAsync(() async => _SeekHandler()))!;
    addTearDown(handler.disposeHandler);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          currentTrackProvider.overrideWith(
            (ref) => Stream.value(
              _mix.copyWith(
                title: 'Đường Về',
                duration: const Duration(minutes: 4),
              ),
            ),
          ),
          trackLoadProvider.overrideWith(
            (ref) => Stream.value(TrackLoadState.ready),
          ),
          smoothPositionProvider.overrideWith(
            (ref) => Stream.value(_at(const Duration(seconds: 6))),
          ),
          lyricsProvider.overrideWith(
            (ref, request) => const SongLyrics(
              synced: [
                LyricLine(timestamp: Duration(seconds: 5), text: 'Câu một'),
                LyricLine(timestamp: Duration(seconds: 9), text: 'Câu hai'),
              ],
              timing: LyricsTiming.unverified,
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: PlayerLyricsSheet())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Câu một\nCâu hai'), findsOneWidget);
    expect(find.text('+0.5s'), findsNothing);

    await tester.tap(find.text('Vẫn chạy'));
    await tester.pumpAndSettle();
    expect(find.text('Câu một'), findsOneWidget);
    expect(find.text('+0.5s'), findsOneWidget);
  });
}
