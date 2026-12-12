import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:listen_music_app/core/audio/app_audio_handler.dart';
import 'package:listen_music_app/core/audio/player_providers.dart';
import 'package:listen_music_app/core/data/lyrics_service.dart';
import 'package:listen_music_app/core/models/lyric_line.dart';
import 'package:listen_music_app/core/models/resolved_audio.dart';
import 'package:listen_music_app/core/models/track.dart';
import 'package:listen_music_app/features/player/presentation/player_lyrics_sheet.dart';
import 'package:listen_music_app/features/player/presentation/player_progress_bar.dart';

const _track = Track(
  id: 'sc_smooth',
  title: 'Bài Hát Thử Nghiệm',
  artist: 'Ca Sĩ',
  album: 'Single',
  coverUrl: '',
  audioUrl: 'https://example.test/full.mp3',
  duration: Duration(seconds: 200),
  genre: MusicGenre.vPop,
  source: 'Audius',
);

class _SmoothTestPlayer extends AudioPlayer {
  final _playingController = StreamController<bool>.broadcast();
  final _processingController = StreamController<ProcessingState>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _errorController = StreamController<PlayerException>.broadcast();
  final _playbackController = StreamController<PlaybackEvent>.broadcast();

  bool _playing = false;
  ProcessingState _processing = ProcessingState.idle;
  final Duration _duration = const Duration(seconds: 200);
  Duration _position = Duration.zero;
  double _speed = 1.0;

  @override
  bool get playing => _playing;

  @override
  ProcessingState get processingState => _processing;

  @override
  Duration? get duration => _duration;

  @override
  Duration get position => _position;

  @override
  Duration get bufferedPosition => _duration;

  @override
  double get speed => _speed;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<ProcessingState> get processingStateStream =>
      _processingController.stream;

  @override
  Stream<Duration?> get durationStream => _durationController.stream;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 200),
    Duration maxPeriod = const Duration(milliseconds: 200),
  }) => _positionController.stream;

  @override
  Stream<Duration> get bufferedPositionStream => Stream.value(bufferedPosition);

  @override
  Stream<PlayerException> get errorStream => _errorController.stream;

  @override
  Stream<PlaybackEvent> get playbackEventStream => _playbackController.stream;

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    _position = initialPosition ?? Duration.zero;
    _processing = ProcessingState.ready;
    _processingController.add(_processing);
    _durationController.add(_duration);
    return _duration;
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed;
  }

  @override
  Future<void> play() async {
    _playing = true;
    _playingController.add(true);
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _playingController.add(false);
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _playingController.add(false);
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    _position = position ?? Duration.zero;
    _positionController.add(_position);
  }

  void setBuffering(bool buffering) {
    _processing = buffering ? ProcessingState.buffering : ProcessingState.ready;
    _processingController.add(_processing);
  }

  @override
  Future<void> dispose() async {
    await _playingController.close();
    await _processingController.close();
    await _durationController.close();
    await _positionController.close();
    await _errorController.close();
    await _playbackController.close();
  }
}

class _SeekTrackingHandler extends AppAudioHandler {
  final List<Duration> seeks = [];
  Completer<void>? pendingSeek;

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    if (pendingSeek != null) {
      await pendingSeek!.future;
    }
  }
}

void main() {
  test(
    'smoothPositionStream emits steady ~100ms updates while playing and stops on pause/buffering',
    () async {
      final player = _SmoothTestPlayer();
      final handler = AppAudioHandler(player: player);
      handler.resolveAudio = (t) => Stream.value(
        ResolvedAudio(
          track: t,
          url: Uri.parse('https://example.test/full.mp3'),
        ),
      );
      addTearDown(handler.disposeHandler);

      final emitted = <Duration>[];
      final sub = handler.smoothPositionStream.listen(
        (pos) => emitted.add(pos.position),
      );
      addTearDown(sub.cancel);

      await handler.playTrack(_track);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      emitted.clear();
      // Chờ khoảng 650ms khi đang phát (kỳ vọng có nhiều mốc tăng đều nhau ~100ms)
      await Future<void>.delayed(const Duration(milliseconds: 650));

      final playingSamples = emitted
          .where((d) => d > Duration.zero)
          .toList();
      expect(playingSamples.length, greaterThanOrEqualTo(4));
      for (var i = 1; i < playingSamples.length; i++) {
        expect(playingSamples[i], greaterThanOrEqualTo(playingSamples[i - 1]));
      }

      // Khi pause, đồng hồ phải dừng ngay tại chỗ
      await handler.pause();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final countAtPause = emitted.length;
      final valueAtPause = emitted.last;
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(emitted.last, valueAtPause);
      expect(emitted.length - countAtPause, lessThanOrEqualTo(1));

      // Khi buffering trong lúc playing = true, đồng hồ cũng phải đứng yên
      await handler.play();
      player.setBuffering(true);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final valueAtBuffer = emitted.last;
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(emitted.last, valueAtBuffer);
    },
  );

  testWidgets(
    'PlayerProgressBar increments seconds smoothly and does not snap back during pending seek',
    (tester) async {
      final handler = (await tester.runAsync(() async => _SeekTrackingHandler()))!;
      addTearDown(handler.disposeHandler);

      final positions = StreamController<PositionData>.broadcast();
      addTearDown(() => unawaited(positions.close()));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            trackLoadProvider.overrideWith(
              (ref) => Stream.value(TrackLoadState.ready),
            ),
            smoothPositionProvider.overrideWith((ref) => positions.stream),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: PlayerProgressBar(
                accentColor: Colors.cyan,
                fallbackDuration: Duration(seconds: 200),
              ),
            ),
          ),
        ),
      );

      for (final sec in [1, 2, 3]) {
        positions.add(
          PositionData(
            position: Duration(seconds: sec),
            bufferedPosition: const Duration(seconds: 30),
            duration: const Duration(seconds: 200),
          ),
        );
        await tester.pump();
        expect(find.text('00:0$sec'), findsOneWidget);
      }

      // Kéo slider tới 50% (100s = 01:40) trong khi seek đang pending
      handler.pendingSeek = Completer<void>();
      final sliderFinder = find.byType(Slider);
      final sliderWidget = tester.widget<Slider>(sliderFinder);
      sliderWidget.onChangeStart?.call(100000);
      sliderWidget.onChanged?.call(100000);
      await tester.pump();
      expect(find.text('01:40'), findsOneWidget);

      // Thả tay (onChangeEnd): gửi position cũ (00:04) từ stream, UI không được giật ngược!
      sliderWidget.onChangeEnd?.call(100000);
      await tester.pump();
      positions.add(
        const PositionData(
          position: Duration(seconds: 4),
          bufferedPosition: Duration(seconds: 30),
          duration: Duration(seconds: 200),
        ),
      );
      await tester.pump();
      expect(find.text('01:40'), findsOneWidget);
      expect(find.text('00:04'), findsNothing);

      handler.pendingSeek!.complete();
      await tester.pumpAndSettle();
      expect(handler.seeks.last, const Duration(seconds: 100));
    },
  );

  testWidgets(
    'PlayerLyricsSheet syncs within <=150ms, reacts to offset buttons, and seeks with offset on tap',
    (tester) async {
      final handler = (await tester.runAsync(() async => _SeekTrackingHandler()))!;
      addTearDown(handler.disposeHandler);

      final positions = StreamController<PositionData>.broadcast();
      addTearDown(() => unawaited(positions.close()));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            currentTrackProvider.overrideWith((ref) => Stream.value(_track)),
            trackLoadProvider.overrideWith(
              (ref) => Stream.value(TrackLoadState.ready),
            ),
            smoothPositionProvider.overrideWith((ref) => positions.stream),
            lyricsProvider.overrideWith(
              (ref, request) => const SongLyrics(
                synced: [
                  LyricLine(
                    timestamp: Duration(seconds: 5),
                    text: 'Dòng một 5s',
                  ),
                  LyricLine(
                    timestamp: Duration(seconds: 10),
                    text: 'Dòng hai 10s',
                  ),
                ],
              ),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: PlayerLyricsSheet())),
        ),
      );

      await tester.pumpAndSettle();

      // Ở 5.100s (sai số 100ms <= 150ms sau mốc 5s), dòng 1 phải active
      positions.add(
        const PositionData(
          position: Duration(milliseconds: 5100),
          bufferedPosition: Duration(seconds: 30),
          duration: Duration(seconds: 200),
        ),
      );
      await tester.pumpAndSettle();

      TextStyle styleOf(String text) =>
          tester.widget<AnimatedDefaultTextStyle>(
            find.ancestor(
              of: find.text(text),
              matching: find.byType(AnimatedDefaultTextStyle),
            ).first,
          ).style;

      expect(styleOf('Dòng một 5s').fontWeight, FontWeight.w800);
      expect(styleOf('Dòng hai 10s').fontWeight, FontWeight.w500);

      // Chuyển sang 9.6s: chưa tới 10s nên vẫn ở dòng 1
      positions.add(
        const PositionData(
          position: Duration(milliseconds: 9600),
          bufferedPosition: Duration(seconds: 30),
          duration: Duration(seconds: 200),
        ),
      );
      await tester.pumpAndSettle();
      expect(styleOf('Dòng một 5s').fontWeight, FontWeight.w800);

      // Bấm +0.5s: effectivePosition = 9.6s + 0.5s = 10.1s -> nhảy sang dòng 2 ngay!
      await tester.tap(find.text('+0.5s'));
      await tester.pumpAndSettle();
      expect(styleOf('Dòng hai 10s').fontWeight, FontWeight.w800);

      // Chạm vào dòng 2 (10s) khi offset = +0.5s -> seek tới 9.5s
      await tester.tap(find.text('Dòng hai 10s'));
      expect(handler.seeks.last, const Duration(milliseconds: 9500));
    },
  );
}
