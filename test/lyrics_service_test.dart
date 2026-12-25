import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/data/lyrics_service.dart';

const LyricsRequest _song = (
  title: '🎧 Đường Về (Official MV) [Lyrics] | TikTok 2025',
  artist: 'Kênh Reup',
  duration: Duration(seconds: 225),
  waveformUrl: null,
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
        waveformUrl: null,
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
                      'duration': 215000,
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
        waveformUrl: null,
      );
      expect(await service.load(jackSong), isNull);
    },
  );

  test(
    'rejects different song with same title by different artist (e.g. Stay - BLACKPINK vs Justin Bieber)',
    () async {
      final service = LyricsService(
        _mockDio((uri) {
          if (uri.host == 'lrclib.net' && uri.path == '/api/search') {
            return (
              200,
              [
                {
                  'trackName': 'Stay',
                  'artistName': 'The Kid LAROI & Justin Bieber',
                  'duration': 142,
                  'syncedLyrics': '[00:05.00]I do the same thing I told you',
                },
              ],
            );
          }
          return (404, {});
        }),
      );
      const blackpinkStay = (
        title: 'Stay - BLACKPINK',
        artist: 'Kpop Channel',
        duration: Duration(seconds: 145),
        waveformUrl: null,
      );
      expect(await service.load(blackpinkStay), isNull);
    },
  );

  test(
    'rejects substring/extra-word song title by same artist (Hồng Nhan vs Hồng Nhan Bạc Phận)',
    () async {
      final service = LyricsService(
        _mockDio((uri) {
          if (uri.host == 'lrclib.net' && uri.path == '/api/search') {
            return (
              200,
              [
                {
                  'trackName': 'Hồng Nhan Bạc Phận',
                  'artistName': 'Jack',
                  'duration': 210,
                  'syncedLyrics': '[00:05.00]Lời của bài hát khác có thêm từ',
                },
              ],
            );
          }
          return (404, {});
        }),
      );
      const hongNhan = (
        title: 'Hồng Nhan - Jack',
        artist: 'Nhạc Hay',
        duration: Duration(seconds: 210),
        waveformUrl: null,
      );
      expect(await service.load(hongNhan), isNull);
    },
  );

  test(
    'never matches artist name as song title via swapped alternate credit',
    () async {
      final service = LyricsService(
        _mockDio((uri) {
          if (uri.host == 'lrclib.net' && uri.path == '/api/search') {
            return (
              200,
              [
                {
                  'trackName': 'Sơn Tùng M-TP',
                  'artistName': 'DJ Khác',
                  'duration': 240,
                  'syncedLyrics': '[00:05.00]Lời bài hát trùng tên ca sĩ',
                },
              ],
            );
          }
          return (404, {});
        }),
      );
      const track = (
        title: 'Sơn Tùng M-TP - Chúng Ta Của Tương Lai',
        artist: 'Reup',
        duration: Duration(seconds: 240),
        waveformUrl: null,
      );
      expect(await service.load(track), isNull);
    },
  );

  test(
    'rejects Chinese NetEase lyrics for an unaccented Vietnamese/Latin track',
    () async {
      final service = LyricsService(
        _mockDio((uri) {
          if (uri.host == 'music.163.com' && uri.path.contains('search')) {
            return (
              200,
              {
                'result': {
                  'songs': [
                    {
                      'id': 999,
                      'name': 'Duong Ve',
                      'duration': 220000,
                      'artists': [
                        {'name': 'An'},
                      ],
                    },
                  ],
                },
              },
            );
          }
          if (uri.host == 'music.163.com' && uri.path == '/api/song/lyric') {
            return (
              200,
              {
                'lrc': {
                  'lyric': '[00:10.00]这是一首完全不同的中文歌曲歌词\n[00:15.00]不应该显示给越南歌曲',
                },
              },
            );
          }
          return (404, {});
        }),
      );
      const unaccentedVn = (
        title: 'Duong Ve - An',
        artist: 'SoundCloud',
        duration: Duration(seconds: 220),
        waveformUrl: null,
      );
      expect(await service.load(unaccentedVn), isNull);
    },
  );

  test(
    'does not stop early on /api/get when duration differs by >3s and prefers closer-duration synced candidate',
    () async {
      final service = LyricsService(
        _mockDio((uri) {
          if (uri.host == 'lrclib.net' && uri.path == '/api/get') {
            return (
              200,
              {
                'trackName': 'Nàng Thơ',
                'artistName': 'Hoàng Dũng',
                'duration': 270,
                'syncedLyrics': '[00:25.00]Bản MV lệch 16 giây',
              },
            );
          }
          if (uri.host == 'lrclib.net' && uri.path == '/api/search') {
            return (
              200,
              [
                {
                  'trackName': 'Nàng Thơ',
                  'artistName': 'Hoàng Dũng',
                  'duration': 254,
                  'syncedLyrics': '[00:10.00]Bản gốc khớp thời lượng chuẩn nhịp',
                },
              ],
            );
          }
          return (404, {});
        }),
      );
      const nangTho = (
        title: 'Nàng Thơ - Hoàng Dũng',
        artist: 'Hoàng Dũng',
        duration: Duration(seconds: 254),
        waveformUrl: null,
      );
      final result = await service.load(nangTho);
      expect(result, isNotNull);
      expect(result!.synced.single.text, 'Bản gốc khớp thời lượng chuẩn nhịp');
      expect(result.candidates.length, 2);
    },
  );

  test('ignores wrong lengths declared for the same lyrics', () async {
    Map<String, Object> record(num duration) => {
      'trackName': 'Người Dưng',
      'artistName': 'Jack - J97',
      'duration': duration,
      'syncedLyrics':
          '[00:32.373]{agent:v1}Áo em tôi nửa mặc\n'
          '[03:32.090]<03:32.09>Chờ <03:32.50>cho nắng qua rèm',
    };
    final service = LyricsService(
      _mockDio(
        (uri) => uri.path == '/api/search'
            ? (200, [record(120), record(167), record(219), record(219.4)])
            : (404, {}),
      ),
    );
    Future<SongLyrics> load(String title, int seconds) async =>
        (await service.load((
          title: title,
          artist: 'Sypher Nvc',
          duration: Duration(seconds: seconds),
          waveformUrl: null,
        )))!;

    final remix = await load('Người Dưng Remix - J97 / Jack', 167);
    expect(remix.duration!.inSeconds, 219);
    expect(remix.candidates, hasLength(1));
    expect(remix.timing, LyricsTiming.unverified);
    expect(remix.synced.map((line) => line.text), [
      'Áo em tôi nửa mặc',
      'Chờ cho nắng qua rèm',
    ]);

    // Chỉ bản khai 2:00 qua được bộ lọc, nhưng lời của nó kéo dài tới 3:32.
    final short = await load('Người Dưng - Jack', 120);
    expect(short.timing, LyricsTiming.unverified);
  });
}
