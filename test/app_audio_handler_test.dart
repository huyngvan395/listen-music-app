import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:listen_music_app/core/audio/app_audio_handler.dart';
import 'package:listen_music_app/core/models/resolved_audio.dart';
import 'package:listen_music_app/core/models/track.dart';

const _song = Track(
  id: 'soundcloud_42',
  title: 'Đường Về',
  artist: 'An',
  album: 'Single',
  coverUrl: '',
  audioUrl: '',
  transcodingUrl: 'https://api-v2.soundcloud.com/media/42/stream/progressive',
  duration: Duration(seconds: 225),
  genre: MusicGenre.vPop,
  source: 'SoundCloud',
);

final _direct = Uri.parse('https://example.test/full.mp3');
final _hls = Uri.parse('https://example.test/signed-playlist');
final _other = Uri.parse('https://example.test/another.mp3');

ResolvedAudio _audio(Track track, Uri uri) =>
    ResolvedAudio(track: track, url: uri, isHls: uri == _hls);

class _TestPlayer extends AudioPlayer {
  final loaded = <UriAudioSource>[];
  final errors = StreamController<PlayerException>.broadcast();
  final playbackStarts = <Duration?>[];
  final failures = <Uri>{};
  int playCount = 0;
  int stopCount = 0;
  Future<void> Function(UriAudioSource)? beforeLoad;
  Duration fakePosition = Duration.zero;
  Duration directDuration = const Duration(seconds: 225);

  Iterable<Uri> get loadedUrls => loaded.map((source) => source.uri);

  @override
  Duration get position => fakePosition;

  @override
  Stream<PlayerException> get errorStream => errors.stream;

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    final source = audioSource as UriAudioSource;
    loaded.add(source);
    playbackStarts.add(initialPosition);
    await beforeLoad?.call(source);
    if (failures.contains(source.uri)) {
      throw PlayerException(403, 'HTTP 403', 0);
    }
    return source.uri == _direct
        ? directDuration
        : const Duration(seconds: 225);
  }

  @override
  Future<void> stop() async => stopCount++;

  @override
  Future<void> pause() async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> play() async => playCount++;

  @override
  Future<void> dispose() async {
    await errors.close();
    await super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'dismisses playback, clears media and keeps the queue available',
    () async {
      final player = _TestPlayer();
      final handler = AppAudioHandler(player: player)
        ..resolveAudio = (track) => Stream.value(_audio(track, _direct));
      addTearDown(handler.disposeHandler);
      await handler.playTrack(_song);
      handler.setSleepAfterCurrentTrack();
      final stoppedBeforeDismiss = player.stopCount;

      await handler.dismissPlayer();

      expect(player.stopCount, stoppedBeforeDismiss + 1);
      expect(handler.mediaItem.value, isNull);
      expect(handler.currentTrack, isNull);
      expect(await handler.currentTrackStream.first, isNull);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.idle,
      );
      expect(handler.playbackState.value.playing, isFalse);
      expect((await handler.sleepTimerStream.first).isActive, isFalse);
      expect(handler.currentQueue, [_song]);

      await handler.playTrack(_song);
      expect(handler.currentTrack, _song);
      expect(player.playCount, 2);
    },
  );

  test(
    'dismissal prevents a pending source from reopening the player',
    () async {
      final player = _TestPlayer();
      final requested = Completer<void>();
      final allowSource = Completer<void>();
      final handler = AppAudioHandler(player: player)
        ..resolveAudio = (track) async* {
          requested.complete();
          await allowSource.future;
          yield _audio(track, _direct);
        };
      addTearDown(handler.disposeHandler);
      final pending = handler.playTrack(_song);
      await requested.future;

      await handler.dismissPlayer();
      allowSource.complete();
      await pending;

      expect(handler.currentTrack, isNull);
      expect(handler.mediaItem.value, isNull);
      expect(player.loaded, isEmpty);
      expect(player.playCount, 0);
    },
  );

  test('switches from progressive to signed HLS after a media error', () async {
    final player = _TestPlayer()..failures.add(_direct);
    final handler = AppAudioHandler(player: player)
      ..resolveAudio = (track) =>
          Stream.fromIterable([_audio(track, _direct), _audio(track, _hls)]);
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_song);

    expect(player.loadedUrls, [_direct, _hls]);
    expect(player.loaded.first, isA<ProgressiveAudioSource>());
    expect(player.loaded.last, isA<HlsAudioSource>());
    expect(player.playCount, 1);
    expect(handler.mediaItem.value?.duration, _song.duration);
    expect(await handler.trackLoadStream.first, TrackLoadState.ready);
  });

  test('plays Audius directly with a URI audio source', () async {
    final track = _song.copyWith(
      id: 'audius_ab12',
      audioUrl: 'https://api.audius.co/v1/tracks/ab12/stream',
      source: 'Audius',
    );
    final player = _TestPlayer();
    final handler = AppAudioHandler(player: player);
    addTearDown(handler.disposeHandler);

    await handler.playTrack(track);

    expect(player.loadedUrls.single, track.audiusStream);
    expect(handler.mediaItem.value?.id, track.id);
    expect(await handler.trackLoadStream.first, TrackLoadState.ready);
  });

  test(
    'rejects a truncated stream when the catalog has full duration',
    () async {
      final player = _TestPlayer()
        ..directDuration = const Duration(seconds: 30);
      final handler = AppAudioHandler(player: player)
        ..resolveAudio = (track) =>
            Stream.fromIterable([_audio(track, _direct), _audio(track, _hls)]);
      addTearDown(handler.disposeHandler);

      await handler.playTrack(_song);

      expect(player.loadedUrls, [_direct, _hls]);
      expect(player.playCount, 1);
      expect(handler.currentTrack?.duration, _song.duration);
    },
  );

  test('keeps the legacy queue ID and prepares the next track', () async {
    final legacy = Track.fromJson({
      ..._song.toJson(),
      'id': 'itunes_vn_123',
      'source': 'iTunes',
      'transcodingUrl': null,
      'audioUrl': 'https://example.test/preview.m4a',
    });
    final player = _TestPlayer();
    final prepared = <String>[];
    final handler = AppAudioHandler(player: player);
    handler.resolveAudio = (_) => Stream.value(_audio(_song, _direct));
    handler.preloadAudio = (track) async => prepared.add(track.id);
    addTearDown(handler.disposeHandler);

    await handler.setQueueAndPlay([legacy, _song.copyWith(id: 'next')]);

    expect(handler.currentTrack?.id, legacy.id);
    expect(handler.currentTrack?.source, 'SoundCloud');
    expect(handler.currentTrack?.transcodingUrl, _song.transcodingUrl);
    expect(handler.queue.value.first.duration, _song.duration);
    expect(prepared, ['next']);
    expect(player.loadedUrls, [_direct]);
  });

  test('late resolution cannot replace a newly selected track', () async {
    final player = _TestPlayer();
    final started = Completer<void>();
    final pending = Completer<void>();
    final handler = AppAudioHandler(player: player)
      ..resolveAudio = (track) async* {
        if (track.id == _song.id) {
          started.complete();
          await pending.future;
          yield _audio(track, _direct);
        } else {
          yield _audio(track, _other);
        }
      };
    addTearDown(handler.disposeHandler);

    final earlier = handler.playTrack(_song);
    await started.future;
    await handler.playTrack(_song.copyWith(id: 'new'));
    pending.complete();
    await earlier;

    expect(player.loadedUrls, [_other]);
    expect(handler.currentTrack?.id, 'new');
  });

  test(
    'resumes at the same position once after duplicate media errors',
    () async {
      final player = _TestPlayer();
      final hlsStarted = Completer<void>();
      final allowHls = Completer<void>();
      player.beforeLoad = (source) async {
        if (source is HlsAudioSource) {
          hlsStarted.complete();
          await allowHls.future;
        }
      };
      final handler = AppAudioHandler(player: player)
        ..resolveAudio = (track) => Stream.fromIterable([
          _audio(track, _direct),
          _audio(track, _direct),
          _audio(track, _hls),
        ]);
      addTearDown(handler.disposeHandler);

      await handler.playTrack(_song);
      player.fakePosition = const Duration(seconds: 2);
      player.errors.add(PlayerException(403, 'HTTP 403', 0));
      await hlsStarted.future;
      expect(await handler.trackLoadStream.first, TrackLoadState.switching);
      final ready = handler.trackLoadStream.firstWhere(
        (state) => state == TrackLoadState.ready,
      );
      player.errors.add(PlayerException(403, 'HTTP 403', 0));
      player.errors.add(PlayerException(403, 'HTTP 403', 0));
      await Future<void>.delayed(Duration.zero);
      allowHls.complete();
      await ready;
      await Future<void>.delayed(Duration.zero);

      expect(player.loadedUrls, [_direct, _hls]);
      expect(player.playbackStarts, [
        Duration.zero,
        const Duration(seconds: 2),
      ]);
      expect(player.playCount, 2);
    },
  );

  test('bounds media attempts and retains the HTTP failure', () async {
    final fourth = Uri.parse('https://example.test/fourth.mp3');
    final player = _TestPlayer()
      ..failures.addAll([_direct, _hls, _other, fourth]);
    final handler = AppAudioHandler(player: player)
      ..resolveAudio = (track) => Stream.fromIterable([
        for (final uri in [_direct, _direct, _hls, _other, fourth])
          _audio(track, uri),
      ]);
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_song);

    expect(player.loadedUrls, [_direct, _hls, _other]);
    expect(player.playCount, 0);
    expect(await handler.trackLoadStream.first, TrackLoadState.failed);
    expect((await handler.loadFailureStream.first)?.statusCode, 403);
  });
}
