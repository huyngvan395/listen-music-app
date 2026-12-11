import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:listen_music_app/core/audio/app_audio_handler.dart';
import 'package:listen_music_app/core/data/music_repository.dart';
import 'package:listen_music_app/core/models/track.dart';
import 'package:listen_music_app/core/utils/vietnamese_normalizer.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _catalogTrack = Track(
  id: 'apple_track',
  title: 'Đường Về',
  artist: 'An',
  album: 'Single',
  coverUrl: '',
  audioUrl: 'https://example.test/preview.m4a',
  duration: Duration(minutes: 3),
  genre: MusicGenre.vPop,
  source: 'iTunes',
);
final _short = Uri.parse('https://example.test/short.m4a');
final _full = Uri.parse('https://example.test/full.m4a');

class _TestPlayer extends AudioPlayer {
  final loaded = <Uri>[];
  int playCount = 0;

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    final uri = (audioSource as UriAudioSource).uri;
    loaded.add(uri);
    return Duration(seconds: uri == _short ? 30 : 182);
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> play() async {
    playCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a preview-only catalog record never opens the preview URL', () async {
    final player = _TestPlayer();
    final handler = AppAudioHandler(player: player);
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_catalogTrack);

    expect(player.loaded, isEmpty);
    expect(player.playCount, 0);
    expect(await handler.trackLoadStream.first, TrackLoadState.unavailable);
  });

  test('tries another stream if the first lasts only 30 seconds', () async {
    final player = _TestPlayer();
    final handler = AppAudioHandler(player: player)
      ..findFullAudioStreams = (_) => Stream.fromIterable([_short, _full]);
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_catalogTrack);

    expect(player.loaded, [_short, _full]);
    expect(player.playCount, 1);
    expect(handler.currentTrack?.duration, const Duration(seconds: 182));
    expect(await handler.trackLoadStream.first, TrackLoadState.ready);
  });

  test('late stream resolution cannot replace a newly selected song', () async {
    final player = _TestPlayer();
    final pending = Completer<Uri>();
    final started = Completer<void>();
    final handler = AppAudioHandler(player: player)
      ..findFullAudioStreams = (_) async* {
        started.complete();
        yield await pending.future;
      };
    addTearDown(handler.disposeHandler);

    final earlier = handler.playTrack(_catalogTrack);
    await started.future;
    await handler.playTrack(
      _catalogTrack.copyWith(
        id: 'new',
        source: 'Audius',
        audioUrl: _full.toString(),
      ),
    );
    pending.complete(_short);
    await earlier;

    expect(player.loaded, [_full]);
    expect(handler.currentTrack?.id, 'new');
  });

  test('search follows provider pages and keeps metadata-only songs', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final dio = Dio();
    addTearDown(dio.close);
    final offsets = <int>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final Object data;
          switch (request.uri.host) {
            case 'api.audius.co':
              final offset = request.queryParameters['offset'] as int;
              offsets.add(offset);
              data = {
                'data': [
                  for (var i = 0; i < (offset == 0 ? 25 : 1); i++)
                    {
                      'id': '${offset + i}',
                      'title': 'Nhạc ${offset + i}',
                      'user': {'name': 'An'},
                      'duration': 180,
                      'is_streamable': true,
                    },
                ],
              };
            case 'itunes.apple.com':
              data = {
                'results': [
                  {
                    'trackId': 149,
                    'trackName': 'Nhạc 0',
                    'artistName': 'An',
                    'trackTimeMillis': 180000,
                  },
                  {
                    'trackId': 150,
                    'trackName': 'Nhạc Việt hiếm',
                    'artistName': 'Bình',
                    'trackTimeMillis': 240000,
                  },
                ],
              };
            case 'api.deezer.com':
              data = {'data': []};
            default:
              data = {
                'data': {'results': [], 'total': 0},
              };
          }
          handler.resolve(Response(requestOptions: request, data: data));
        },
      ),
    );
    final repository = MusicRepository(dio: dio, prefs: prefs);

    final curated = repository.getKnownTracks().firstWhere(
      (track) => track.id == 'vpop_1',
    );
    expect(curated.needsFullAudio, isTrue);

    final first = await repository.smartSearch('nhac');
    expect(first.hasMore, isTrue);
    final matchingTracks = first.tracks.where(
      (track) => track.title == 'Nhạc 0',
    );
    expect(matchingTracks.single.source, 'Audius');
    expect(
      first.tracks
          .singleWhere((track) => track.title == 'Nhạc Việt hiếm')
          .audioUrl,
      isEmpty,
    );

    final next = await repository.smartSearch('nhac', previous: first);
    expect(offsets, [0, 25]);
    expect(next.tracks.any((track) => track.id == 'audius_25'), isTrue);
    expect(next.hasMore, isFalse);
  });

  test('preserves Korean and Japanese when normalizing catalog names', () {
    expect(VietnameseNormalizer.normalize('アイドル / 아이유'), 'アイドル 아이유');
    expect(VietnameseNormalizer.matchScore('夜に駆ける', '夜に駆ける'), 1);
  });
}
