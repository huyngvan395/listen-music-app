import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/data/lyrics_service.dart';

const LyricsRequest _song = (
  title: '🎧 Đường Về (Official MV) [Lyrics] | TikTok 2025',
  artist: 'Kênh Reup',
  duration: Duration(seconds: 225),
  embeddedLrc: null,
);

Dio _mockDio((int, Object) Function(Uri) reply) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        final (status, data) = reply(request.uri);
        final response = Response<dynamic>(
          requestOptions: request,
          statusCode: status,
          data: data,
        );
        if (status >= 400) {
          handler.reject(
            DioException.badResponse(
              statusCode: status,
              requestOptions: request,
              response: response,
            ),
          );
        } else {
          handler.resolve(response);
        }
      },
    ),
  );
  addTearDown(() => dio.close(force: true));
  return dio;
}

void main() {
  test(
    'LRCLIB exact uses the extracted credit and caches a concurrent lookup',
    () async {
      var calls = 0;
      final service = LyricsService(
        _mockDio((uri) {
          calls++;
          expect(uri.path, '/api/get');
          expect(uri.queryParameters, {
            'track_name': 'Thiên Thần',
            'artist_name': 'Hà Nhi x Khắc Việt',
            'duration': '225',
          });
          return (
            200,
            {'syncedLyrics': '[01:23.45] Dòng đầu\n[01:35.004] Dòng sau'},
          );
        }),
      );
      const request = (
        title: 'Thiên Thần - Hà Nhi x Khắc Việt (Audio)',
        artist: 'Kênh Reup',
        duration: Duration(seconds: 225),
        embeddedLrc: null,
      );
      final results = await Future.wait([
        service.load(request),
        service.load(request),
      ]);
      expect(
        results.first!.synced.map((line) => line.timestamp.inMilliseconds),
        [83450, 95004],
      );
      expect(await service.load(request), same(results.first));
      expect(calls, 1);
    },
  );

  test(
    'retries LRCLIB without the uploader and ranks matching unaccented titles',
    () async {
      final queries = <String>[];
      final service = LyricsService(
        _mockDio((uri) {
          if (uri.path == '/api/get') return (404, {});
          expect(uri.path, '/api/search');
          final query = uri.queryParameters['q']!;
          queries.add(query);
          if (query.contains('Reup')) return (200, []);
          return (
            200,
            [
              {
                'trackName': 'Đường Về Nhà',
                'artistName': 'Khác',
                'duration': 225,
                'syncedLyrics': '[00:02] Sai bài',
              },
              {
                'trackName': 'Duong Ve',
                'artistName': 'An',
                'duration': 215,
                'plainLyrics': 'Văn bản',
              },
              {
                'trackName': 'Duong Ve',
                'artistName': 'An',
                'duration': 245,
                'syncedLyrics': '[00:10] Bản gần hơn',
              },
              {
                'trackName': 'Đường Về',
                'artistName': 'An',
                'duration': 258,
                'syncedLyrics': '[00:10] Bản xa hơn',
              },
            ],
          );
        }),
      );
      final lyrics = await service.load(_song);
      expect(queries, ['Đường Về Kênh Reup', 'Đường Về']);
      expect(lyrics!.synced.single.text, 'Bản gần hơn');
    },
  );

  test('uses NetEase LRC when LRCLIB has only plain text', () async {
    final paths = <String>[];
    final service = LyricsService(
      _mockDio((uri) {
        paths.add(uri.path);
        switch (uri.path) {
          case '/api/get':
            return (200, {'plainLyrics': 'Văn bản LRCLIB'});
          case '/api/search':
            return (200, []);
          case '/api/search/get/web':
            return (200, {'code': 200});
          case '/api/search/get':
            expect(uri.queryParameters['s'], 'Đường Về Kênh Reup');
            return (
              200,
              {
                'result': {
                  'songs': [
                    {
                      'id': 123,
                      'name': 'Duong Ve',
                      'duration': 190000,
                      'artists': [
                        {'name': 'An'},
                      ],
                    },
                    {'id': 124, 'name': 'Bài khác', 'duration': 225000},
                  ],
                },
              },
            );
          case '/api/song/lyric':
            expect(uri.queryParameters, {
              'id': '123',
              'lv': '1',
              'kv': '1',
              'tv': '-1',
            });
            return (
              200,
              {
                'lrc': {'lyric': '[01:23.45] Lời đồng bộ NetEase'},
              },
            );
          default:
            fail('Unexpected path ${uri.path}');
        }
      }),
    );
    final lyrics = await service.load(_song);
    expect(
      lyrics!.synced.single.timestamp,
      const Duration(milliseconds: 83450),
    );
    expect(lyrics.synced.single.text, 'Lời đồng bộ NetEase');
    expect(paths, [
      '/api/get',
      '/api/search',
      '/api/search',
      '/api/search/get/web',
      '/api/search/get',
      '/api/song/lyric',
    ]);
  });

  test(
    'continues after unavailable providers and uses Lyrics.ovh plain text',
    () async {
      final hosts = <String>{};
      final service = LyricsService(
        _mockDio((uri) {
          hosts.add(uri.host);
          if (uri.host != 'api.lyrics.ovh') return (503, {});
          expect(uri.pathSegments, ['v1', 'Kênh Reup', 'Đường Về']);
          return (200, {'lyrics': 'Lời văn bản'});
        }),
      );
      final lyrics = await service.load(_song);
      expect(hosts, {'lrclib.net', 'music.163.com', 'api.lyrics.ovh'});
      expect(lyrics!.synced, isEmpty);
      expect(lyrics.plain, 'Lời văn bản');
    },
  );

  test('a cached miss can be evicted to retry the same title', () async {
    var getCalls = 0;
    final service = LyricsService(
      _mockDio((uri) {
        if (uri.host == 'lrclib.net' && uri.path == '/api/get') {
          if (++getCalls > 1) return (200, {'syncedLyrics': '[00:05] Lời mới'});
        }
        return (404, {});
      }),
    );
    expect(await service.load(_song), isNull);
    expect(await service.load(_song), isNull);
    expect(getCalls, 1);
    service.evict(_song);
    expect((await service.load(_song))?.synced.single.text, 'Lời mới');
    expect(getCalls, 2);
  });

  test(
    'rejects English false-positive lyrics for Vietnamese song "NGƯỜI DƯNG"',
    () async {
      final service = LyricsService(
        _mockDio((uri) {
          if (uri.host == 'lrclib.net' && uri.path == '/api/search') {
            return (
              200,
              [
                {
                  'trackName': 'All Work and No Play',
                  'artistName': 'Paul R. Wallner (Jack)',
                  'duration': 210,
                  'syncedLyrics':
                      '[00:05.00]Makes jack a dull boy\n[00:10.00]Give my gods a try',
                },
              ],
            );
          }
          return (404, {});
        }),
      );
      const jackSong = (
        title: 'JACK - J97 NGƯỜI DƯNG Album TAM THÁI TỬ - Track No.2 - J97',
        artist: 'Đăng Quý',
        duration: Duration(seconds: 215),
        embeddedLrc: null,
      );
      expect(await service.load(jackSong), isNull);
    },
  );
}
