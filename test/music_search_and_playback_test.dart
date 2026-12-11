import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:listen_music_app/core/audio/app_audio_handler.dart';
import 'package:listen_music_app/core/data/full_audio_resolver.dart';
import 'package:listen_music_app/core/data/music_repository.dart';
import 'package:listen_music_app/core/data/remote_music_service.dart';
import 'package:listen_music_app/core/models/resolved_audio.dart';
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
final _preview = Uri.parse(_catalogTrack.audioUrl);
final _fullAudio = ResolvedAudio(url: _full, isFullTrack: true);

class _TestPlayer extends AudioPlayer {
  final loaded = <Uri>[];
  int playCount = 0;
  bool _playing = false;

  @override
  bool get playing => _playing;

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    final uri = switch (audioSource) {
      ClippingAudioSource(:final child) => child.uri,
      UriAudioSource(:final uri) => uri,
      _ => throw StateError('unexpected audio source'),
    };
    loaded.add(uri);
    return Duration(seconds: uri == _short || uri == _preview ? 30 : 182);
  }

  @override
  Future<void> stop() => pause();

  @override
  Future<void> pause() async {
    _playing = false;
  }

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> play() async {
    _playing = true;
    playCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('old saved iTunes tracks fall back to their preview URL', () async {
    final player = _TestPlayer();
    final handler = AppAudioHandler(player: player);
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_catalogTrack);

    expect(player.loaded, [_preview]);
    expect(player.playCount, 1);
    expect(await handler.trackLoadStream.first, TrackLoadState.ready);
    expect((await handler.playbackEditionStream.first)?.isFullTrack, isFalse);
    expect(handler.mediaItem.value?.duration, const Duration(seconds: 30));
    expect(handler.currentTrack?.duration, const Duration(minutes: 3));
  });

  test(
    'falls back when a presumed full stream lasts only 30 seconds',
    () async {
      final player = _TestPlayer();
      final handler = AppAudioHandler(player: player)
        ..resolveAudio =
            (_, {required bool fullOnly, Uri? rejectedUrl}) async =>
                ResolvedAudio(url: _short, isFullTrack: true);
      addTearDown(handler.disposeHandler);

      await handler.playTrack(_catalogTrack);

      expect(player.loaded, [_short, _preview]);
      expect(player.playCount, 1);
      expect((await handler.playbackEditionStream.first)?.isFullTrack, isFalse);
    },
  );

  test('a stalled full lookup plays the preview at the deadline', () async {
    final player = _TestPlayer();
    final pending = Completer<ResolvedAudio?>();
    final handler = AppAudioHandler(player: player)
      ..resolveAudio = (_, {required bool fullOnly, Uri? rejectedUrl}) =>
          pending.future;
    addTearDown(handler.disposeHandler);

    final started = Stopwatch()..start();
    final request = handler.playTrack(_catalogTrack);
    expect(player.loaded, isEmpty);
    await request.timeout(const Duration(seconds: 8));

    expect(started.elapsed, greaterThan(const Duration(seconds: 5)));
    expect(player.loaded, [_preview]);
    expect(player.playCount, 1);
    pending.complete(_fullAudio);
    await Future<void>.delayed(Duration.zero);
    expect(player.loaded, [_preview]);
  });

  test(
    'manual retry keeps preview playing and switches to full audio',
    () async {
      final player = _TestPlayer();
      final pending = Completer<ResolvedAudio?>();
      final handler = AppAudioHandler(player: player)
        ..resolveAudio =
            (_, {required bool fullOnly, Uri? rejectedUrl}) async =>
                fullOnly ? pending.future : null;
      addTearDown(handler.disposeHandler);

      await handler.playTrack(_catalogTrack);
      final upgrade = handler.tryFullAudio();
      expect((await handler.playbackEditionStream.first)?.isUpgrading, isTrue);
      expect(player.playing, isTrue);
      expect(player.loaded, [_preview]);

      pending.complete(_fullAudio);
      expect(await upgrade, isTrue);
      expect(player.loaded, [_preview, _full]);
      expect(player.playCount, 2);
      expect((await handler.playbackEditionStream.first)?.isFullTrack, isTrue);
      expect(handler.mediaItem.value?.duration, const Duration(seconds: 182));
    },
  );

  test('keeps the preview when a manual full lookup returns nothing', () async {
    final player = _TestPlayer();
    final handler = AppAudioHandler(player: player)
      ..resolveAudio = (_, {required bool fullOnly, Uri? rejectedUrl}) async =>
          null;
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_catalogTrack);

    expect(await handler.tryFullAudio(), isFalse);
    expect(player.loaded, [_preview]);
    expect(player.playing, isTrue);
    expect((await handler.playbackEditionStream.first)?.isUpgrading, isFalse);
  });

  test('restores the preview after an invalid manual upgrade', () async {
    final player = _TestPlayer();
    final handler = AppAudioHandler(player: player)
      ..resolveAudio = (_, {required bool fullOnly, Uri? rejectedUrl}) async =>
          fullOnly ? ResolvedAudio(url: _short, isFullTrack: true) : null;
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_catalogTrack);
    expect(await handler.tryFullAudio(), isFalse);

    expect(player.loaded, [_preview, _short, _preview]);
    expect(player.playing, isTrue);
    expect(await handler.trackLoadStream.first, TrackLoadState.ready);
  });

  test('late stream resolution cannot replace a newly selected song', () async {
    final player = _TestPlayer();
    final pending = Completer<ResolvedAudio?>();
    final started = Completer<void>();
    final handler = AppAudioHandler(player: player)
      ..resolveAudio =
          (track, {required bool fullOnly, Uri? rejectedUrl}) async {
            if (track.id == 'new') return _fullAudio;
            started.complete();
            return pending.future;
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
    pending.complete(_fullAudio);
    await earlier;

    expect(player.loaded, [_full]);
    expect(handler.currentTrack?.id, 'new');
  });

  test(
    'uses Piped after YouTube and caches the highest bitrate stream',
    () async {
      final dio = Dio();
      addTearDown(dio.close);
      final requests = <String>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request.uri.host + request.uri.path);
            final body = switch ((request.uri.host, request.uri.path)) {
              ('pipedapi.kavin.rocks', '/search') => {'items': []},
              ('api.piped.private.coffee', '/search') => {
                'items': [
                  {
                    'title': 'Đường Về',
                    'uploaderName': 'An',
                    'duration': 22,
                    'url': '/watch?v=abcdefghijk',
                  },
                  {
                    'title': 'Đường Về',
                    'uploaderName': 'An',
                    'duration': 182,
                    'url': '/watch?v=abcdefghijL',
                  },
                ],
              },
              ('api.piped.private.coffee', '/streams/abcdefghijL') => {
                'audioStreams': [
                  {'url': _short.toString(), 'bitrate': 64},
                  {'url': _full.toString(), 'bitrate': 128},
                ],
              },
              _ => throw StateError('unexpected request: ${request.uri}'),
            };
            handler.resolve(Response(requestOptions: request, data: body));
          },
        ),
      );
      final resolver = FullAudioResolver(
        dio,
        RemoteMusicService(dio),
        youtubeLookup: (_) async {
          requests.add('YouTube');
          throw StateError('test manifest failure');
        },
      );

      final resolved = await resolver.resolve(_catalogTrack);
      expect(resolved?.url, _full, reason: requests.join(', '));
      expect(resolved?.isFullTrack, isTrue);
      expect((await resolver.resolve(_catalogTrack))?.url, _full);
      expect(requests, [
        'YouTube',
        'pipedapi.kavin.rocks/search',
        'api.piped.private.coffee/search',
        'api.piped.private.coffee/streams/abcdefghijL',
      ]);
    },
  );

  test('returns the original preview if all full sources are empty', () async {
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          handler.resolve(
            Response(requestOptions: request, data: {'items': [], 'data': []}),
          );
        },
      ),
    );
    final resolver = FullAudioResolver(
      dio,
      RemoteMusicService(dio),
      youtubeLookup: (_) async => null,
    );

    final resolved = await resolver.resolve(_catalogTrack);
    expect(resolved?.url, _preview);
    expect(resolved?.isFullTrack, isFalse);
    expect(await resolver.resolve(_catalogTrack, fullOnly: true), isNull);
  });

  test('Audius fallback requires the same recording and artist', () async {
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final matchingHost =
              request.uri.host == 'discoveryprovider.audius.co';
          handler.resolve(
            Response(
              requestOptions: request,
              data: {
                'items': [],
                'data': [
                  if (matchingHost) ...[
                    {
                      'id': 'wrong',
                      'title': 'Đường Về',
                      'user': {'name': 'Bình'},
                      'duration': 180,
                    },
                    {
                      'id': 'right',
                      'title': 'Duong Ve',
                      'user': {'name': 'An'},
                      'duration': 182,
                    },
                  ],
                ],
              },
            ),
          );
        },
      ),
    );
    final resolver = FullAudioResolver(
      dio,
      RemoteMusicService(dio),
      youtubeLookup: (_) async => null,
    );

    final resolved = await resolver.resolve(_catalogTrack);
    expect(resolved?.isFullTrack, isTrue);
    expect(resolved?.url.host, 'discoveryprovider.audius.co');
    expect(resolved?.url.path, '/v1/tracks/right/stream');
  });

  test('iTunes grows the search window when its offset is ignored', () async {
    final dio = Dio();
    addTearDown(dio.close);
    final requests = <(int, int)>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final limit = request.queryParameters['limit'] as int;
          final offset = request.queryParameters['offset'] as int;
          requests.add((limit, offset));
          handler.resolve(
            Response(
              requestOptions: request,
              data: {
                'results': [
                  for (var i = 0; i < limit.clamp(0, 75); i++)
                    {
                      'trackId': i,
                      'trackName': 'Nhạc ${i + 1}',
                      'artistName': 'An',
                    },
                ],
              },
            ),
          );
        },
      ),
    );
    final remote = RemoteMusicService(dio);
    final first = await remote.searchAnySong('An', pages: {'us': 0});
    final second = await remote.searchAnySong('An', pages: first.nextPages);

    expect(requests, [(50, 0), (50, 50), (100, 0)]);
    expect(second.tracks, hasLength(25));
    expect(second.tracks.first.title, 'Nhạc 51');
    expect(second.nextPages, isEmpty);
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
                    'previewUrl': _preview.toString(),
                    'artworkUrl100': 'https://example.test/100x100bb.jpg',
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
    expect(matchingTracks.single.previewUri, _preview);
    expect(
      matchingTracks.single.coverUrl,
      'https://example.test/600x600bb.jpg',
    );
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
