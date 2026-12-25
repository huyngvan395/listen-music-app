import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/data/audius_service.dart';
import 'package:listen_music_app/core/data/full_audio_resolver.dart';
import 'package:listen_music_app/core/data/music_repository.dart';
import 'package:listen_music_app/core/data/remote_music_service.dart';
import 'package:listen_music_app/core/data/soundcloud_service.dart';
import 'package:listen_music_app/core/models/track.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _oldId = '01234567890123456789012345678901';
const _newId = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef';
const _clientIdKey = 'soundcloud_client_id';
const _node = 'https://node.example.test';
const _soundCloudHost = 'api-v2.soundcloud.com';

class _Adapter implements HttpClientAdapter {
  final ResponseBody Function(Uri uri) respond;

  _Adapter(this.respond);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options.uri);

  @override
  void close({bool force = false}) {}
}

Dio _mockDio(ResponseBody Function(Uri uri) respond) {
  final dio = Dio()..httpClientAdapter = _Adapter(respond);
  addTearDown(() => dio.close(force: true));
  return dio;
}

ResponseBody _json(Object data, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

String _transcoding(int id, String protocol) =>
    'https://$_soundCloudHost/media/$id/stream/$protocol';

Map<String, Object> _scTrack(
  int id, {
  String title = 'Đường Về',
  String artist = 'An',
  int duration = 225000,
  bool streamable = true,
  String policy = 'ALLOW',
  bool snipped = false,
}) => {
  'id': id,
  'title': title,
  'duration': duration,
  'streamable': streamable,
  'policy': policy,
  'user': {
    'username': artist,
    'avatar_url': 'https://i1.sndcdn.com/a-large.jpg',
  },
  'media': {
    'transcodings': [
      {
        'url': _transcoding(id, 'hls'),
        'snipped': snipped,
        'format': {'protocol': 'hls'},
      },
      {
        'url': _transcoding(id, 'progressive'),
        'snipped': snipped,
        'format': {'protocol': 'progressive', 'mime_type': 'audio/mpeg'},
      },
    ],
  },
};

Map<String, Object> _audiusTrack(
  String id, {
  String title = 'Đường Về',
  String genre = 'Electronic',
  bool gated = false,
}) => {
  'id': id,
  'title': title,
  'duration': 225,
  'genre': genre,
  'is_streamable': true,
  'is_stream_gated': gated,
  'access': {'stream': !gated},
  'user': {'name': 'An'},
  'artwork': {'480x480': 'https://art.example.test/cover.jpg'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({_clientIdKey: _oldId});
    prefs = await SharedPreferences.getInstance();
  });

  group('SoundCloudService', () {
    test('refreshes a rejected cached ID once for parallel searches', () async {
      final calls = <String>[];
      final dio = _mockDio((uri) {
        calls.add(uri.path);
        if (uri.host == 'soundcloud.com') {
          return ResponseBody.fromString(
            '<script src="https://a-v2.sndcdn.com/assets/first.js"></script>'
            '<script src="https://a-v2.sndcdn.com/assets/last.js"></script>',
            200,
          );
        }
        if (uri.path == '/assets/last.js') {
          return ResponseBody.fromString('{client_id:"$_newId"}', 200);
        }
        expect(uri.path, '/search/tracks');
        final id = uri.queryParameters['client_id'];
        if (id == _oldId) return _json({}, status: 401);
        expect(id, _newId);
        return _json({
          'collection': [_scTrack(1)],
        });
      });
      final service = SoundCloudService(dio, prefs);

      final pages = await Future.wait([
        service.searchTracks('Đường Về'),
        service.searchTracks('Duong Ve'),
      ]);

      expect(pages.expand((page) => page.tracks), hasLength(2));
      expect(calls.where((path) => path == '/assets/last.js'), hasLength(1));
      expect(calls, isNot(contains('/assets/first.js')));
      expect(calls.where((path) => path == '/search/tracks'), hasLength(4));
      expect(prefs.getString(_clientIdKey), _newId);
      expect(await SoundCloudService(dio, prefs).getClientId(), _newId);
    });

    test('stops after one refresh when the API still refuses access', () async {
      var searches = 0;
      final dio = _mockDio((uri) {
        if (uri.host == 'soundcloud.com') {
          return ResponseBody.fromString(
            '<script src="https://a-v2.sndcdn.com/assets/app.js"></script>',
            200,
          );
        }
        if (uri.host == 'a-v2.sndcdn.com') {
          return ResponseBody.fromString('client_id:"$_newId"', 200);
        }
        searches++;
        return _json({}, status: 403);
      });
      final service = SoundCloudService(dio, prefs);

      await expectLater(
        service.searchTracks('Test'),
        throwsA(
          isA<DioException>().having(
            (error) => error.response?.statusCode,
            'status',
            403,
          ),
        ),
      );
      expect(searches, 2);
    });

    test(
      'filters short, preview and blocked tracks and uses raw offsets',
      () async {
        final dio = _mockDio((uri) {
          expect(uri.queryParameters, containsPair('q', 'Hà Nhi'));
          expect(uri.queryParameters, containsPair('limit', '40'));
          expect(uri.queryParameters, containsPair('offset', '40'));
          return _json({
            'collection': [
              _scTrack(1, duration: 45000),
              _scTrack(2, duration: 44999),
              _scTrack(3, policy: 'SNIP'),
              _scTrack(4, policy: 'BLOCK'),
              _scTrack(5, streamable: false),
              _scTrack(6, snipped: true),
              _scTrack(7)
                ..['artwork_url'] = 'https://i1.sndcdn.com/cover-large.jpg'
                ..['description'] = '[04:15] Đường Về',
            ],
            'next_href': 'https://$_soundCloudHost/search/tracks?offset=80',
          });
        });
        final page = await SoundCloudService(
          dio,
          prefs,
        ).searchTracks('Hà Nhi', offset: 40);

        expect(page.nextOffset, 80);
        expect(page.tracks.map((track) => track.id), [
          'soundcloud_1',
          'soundcloud_7',
        ]);
        expect(page.tracks.first.coverUrl, endsWith('a-t500x500.jpg'));
        expect(page.tracks.last.coverUrl, endsWith('cover-t500x500.jpg'));
        expect(page.tracks.last.description, '[04:15] Đường Về');
        expect(
          page.tracks.first.transcodingUrl,
          _transcoding(1, 'progressive'),
        );
        expect(page.tracks.first.hlsTranscodingUrl, _transcoding(1, 'hls'));
      },
    );
  });

  test('recordings include official previews with their full length', () async {
    SharedPreferences.setMockInitialValues({'soundcloud_client_id': 'a' * 32});
    final dio = _mockDio(
      (_) => _json({
        'collection': [
          _scTrack(3, duration: 30000, policy: 'SNIP')
            ..['full_duration'] = 254500
            ..['waveform_url'] = 'https://wave.sndcdn.com/abc_m.png',
          _scTrack(4)..['waveform_url'] = 'https://evil.example/abc_m.json',
        ],
      }),
    );
    final recordings = await SoundCloudService(
      dio,
      await SharedPreferences.getInstance(),
    ).searchRecordings('Nàng Thơ');
    expect(recordings.single.duration, const Duration(milliseconds: 254500));
    expect(
      recordings.single.waveformUrl,
      'https://wave.sndcdn.com/abc_m.json',
    );
  });

  group('AudiusService', () {
    test(
      'discovers a node, excludes gated tracks and builds full URLs',
      () async {
        final dio = _mockDio((uri) {
          if (uri.path.isEmpty) {
            return _json({
              'data': [_node],
            });
          }
          expect(uri.host, 'node.example.test');
          expect(
            uri.queryParameters,
            containsPair('app_name', 'listen_music_app'),
          );
          expect(uri.queryParameters, containsPair('offset', '40'));
          return _json({
            'data': [
              _audiusTrack('1', title: 'Night Rain', genre: 'Ambient'),
              _audiusTrack('2', gated: true),
            ],
          });
        });
        final service = AudiusService(dio);
        final page = await service.searchTracks(
          'Night Rain',
          offset: 40,
          lofiCategory: 'Night Rain',
        );
        final track = page.tracks.single;

        expect(track.genre, MusicGenre.lofi);
        expect(track.lofiCategory, 'Night Rain');
        expect(track.duration, const Duration(seconds: 225));
        expect(
          track.audiusStream.toString(),
          '$_node/v1/tracks/1/stream?app_name=listen_music_app',
        );
        expect(page.nextOffset, isNull);
      },
    );

    test('falls back to the discovery provider for trending', () async {
      final dio = _mockDio((uri) {
        if (uri.host == 'api.audius.co') return _json({}, status: 503);
        expect(uri.host, 'discoveryprovider.audius.co');
        expect(uri.path, '/v1/tracks/trending');
        expect(
          uri.queryParameters,
          containsPair('app_name', 'listen_music_app'),
        );
        return _json({
          'data': [_audiusTrack('edm')],
        });
      });

      final tracks = await AudiusService(dio).trendingTracks();

      expect(tracks.single.genre, MusicGenre.edm);
      expect(tracks.single.audiusStream?.host, 'discoveryprovider.audius.co');
    });
  });

  test(
    'search deduplicates across sources and prefers the relevant catalog',
    () async {
      final dio = _mockDio((uri) {
        if (uri.host == _soundCloudHost) {
          return _json({
            'collection': [_scTrack(1)],
            'next_href': 'https://$_soundCloudHost/search/tracks?offset=40',
          });
        }
        if (uri.path.isEmpty) {
          return _json({
            'data': [_node],
          });
        }
        return _json({
          'data': [
            _audiusTrack('same', title: 'Duong Ve'),
            _audiusTrack('edm', title: 'EDM remix'),
          ],
        });
      });
      final remote = RemoteMusicService(
        soundCloud: SoundCloudService(dio, prefs),
        audius: AudiusService(dio),
      );

      final mainstream = await remote.searchTracks('Duong Ve');
      final remix = await remote.searchTracks('Remix');

      expect(mainstream.tracks.map((track) => track.id), [
        'soundcloud_1',
        'audius_edm',
      ]);
      expect(mainstream.nextPages, {'SoundCloud': 40});
      expect(remix.tracks.map((track) => track.id), [
        'audius_same',
        'audius_edm',
      ]);
    },
  );

  test(
    'smart search queries both accents and continues the remaining offsets',
    () async {
      final offsets = <String, List<String?>>{};
      final dio = _mockDio((uri) {
        if (uri.host == _soundCloudHost) {
          final term = uri.queryParameters['q']!;
          final offset = uri.queryParameters['offset'];
          (offsets[term] ??= []).add(offset);
          return _json({
            'collection': [
              if (offset == '0')
                _scTrack(1)
              else
                _scTrack(2, title: 'Đường Về Nhà'),
            ],
            'next_href': offset == '0' && term == 'Đường Về'
                ? 'https://$_soundCloudHost/search/tracks?offset=40'
                : null,
          });
        }
        if (uri.path.isEmpty) {
          return _json({
            'data': [_node],
          });
        }
        return _json({'data': []});
      });
      final repository = MusicRepository(dio: dio, prefs: prefs);
      final first = await repository.smartSearch('Đường Về');
      final second = await repository.smartSearch('Đường Về', previous: first);

      expect(first.tracks.single.id, 'soundcloud_1');
      expect(offsets, {
        'Đường Về': ['0', '40'],
        'duong ve': ['0'],
      });
      expect(second.tracks.map((track) => track.id), [
        'soundcloud_1',
        'soundcloud_2',
      ]);
      expect(second.hasMore, isFalse);
    },
  );

  test(
    'home and regional charts use SoundCloud and Studio uses Audius',
    () async {
      final queries = <String>{};
      final dio = _mockDio((uri) {
        if (uri.host == _soundCloudHost) {
          final query = uri.queryParameters['q']!;
          queries.add(query);
          return _json({
            'collection': [
              if (query == 'K-Pop')
                _scTrack(99, title: 'K-Pop Mix', duration: 4200000)
                  ..['playback_count'] = 1000,
              _scTrack(queries.length, title: query),
            ],
          });
        }
        if (uri.host == 'api.audius.co') {
          return _json({
            'data': [_node],
          });
        }
        final query = uri.queryParameters['query'] ?? 'trending';
        return _json({
          'data': [
            _audiusTrack(
              query,
              title: query,
              genre: query == 'Indie' ? 'Indie' : 'Electronic',
            ),
          ],
        });
      });
      final remote = RemoteMusicService(
        soundCloud: SoundCloudService(dio, prefs),
        audius: AudiusService(dio),
      );
      final home = await remote.fetchHomeTracks();
      final korean = await remote.fetchCountryTopTracks('kr');
      final global = await remote.fetchCountryTopTracks('global');
      final studio = await remote.fetchLofiTracks();

      expect(
        queries,
        containsAll(['V-Pop hot', 'US-UK Hits', 'K-Pop', 'Ballad Việt']),
      );
      expect(home.map((track) => track.source).toSet(), {
        'SoundCloud',
        'Audius',
      });
      expect(korean.first.genre, MusicGenre.kPop);
      expect(korean.first.countryCode, 'KR');
      expect(korean.first.title, 'K-Pop');
      expect(korean.last.title, 'K-Pop Mix');
      expect(global.map((track) => track.source).toSet(), {
        'SoundCloud',
        'Audius',
      });
      expect(studio.map((track) => track.source).toSet(), {'Audius'});
      expect(studio.map((track) => track.lofiCategory), contains('Night Rain'));
    },
  );

  test(
    'legacy matches keep the library ID and resolve fresh URLs on each play',
    () async {
      var lookups = 0;
      var streamRequests = 0;
      final dio = _mockDio((uri) {
        if (uri.path == '/search/tracks') {
          lookups++;
          expect(uri.queryParameters, containsPair('q', 'Đường Về An'));
          return _json({
            'collection': [
              _scTrack(1, artist: 'Other'),
              _scTrack(2, title: 'Đường Về An'),
            ],
          });
        }
        expect(uri.path, Uri.parse(_transcoding(2, 'progressive')).path);
        streamRequests++;
        return _json({
          'url':
              'https://media.example.test/full.mp3?signature=$streamRequests',
        });
      });
      final legacy = Track.fromJson({
        'id': 'ytm_saved123',
        'source': 'YouTube Music',
        'title': 'Đường Về',
        'artist': 'An',
        'coverUrl': '',
        'audioUrl': 'https://example.test/old-preview.mp3',
        'videoId': 'saved123',
        'durationMs': 225000,
      });
      final resolver = FullAudioResolver(
        SoundCloudService(dio, prefs),
        AudiusService(dio),
      );

      expect(legacy.audioUrl, isEmpty);
      expect(legacy.hasStreamIdentity, isFalse);
      await resolver.preload(legacy);
      expect(streamRequests, 0);
      final first = await resolver.resolve(legacy).first;
      final stored = Track.fromJson(first.track.toJson());
      final second = await resolver.resolve(stored).first;

      expect(first.track.id, legacy.id);
      expect(stored.source, 'SoundCloud');
      expect(stored.transcodingUrl, _transcoding(2, 'progressive'));
      expect(first.url, isNot(second.url));
      expect(lookups, 1);
      expect(streamRequests, 2);
    },
  );
}
