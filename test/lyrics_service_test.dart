import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/data/lyrics_service.dart';
import 'package:listen_music_app/core/utils/lrc_parser.dart';

const LyricsRequest _song = (
  title: 'Đường Về (Official MV) [Lyrics] | Upload',
  artist: 'An feat. Bình',
  duration: Duration(seconds: 225),
  embeddedLrc: null,
);

Dio _mockDio((int, Object) Function(RequestOptions) reply) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        final (status, data) = reply(request);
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
  test('cleans release annotations while keeping meaningful parentheses', () {
    for (final title in [
      'Đường Về (Official MV) [Lyrics] | An',
      'Đường Về (Audio) (feat. Bình)',
      'Đường Về feat. Bình',
      'Đường Về ft. Bình',
      'Đường Về [Lofi ver]',
      'Đường Về Remix',
      'Đường Về - DJ An Remix',
    ]) {
      expect(LyricsService.cleanTitle(title), 'Đường Về');
    }
    expect(LyricsService.cleanTitle('Đường Về (Phần 2)'), 'Đường Về (Phần 2)');
  });

  test(
    'parses LRC fractions and reuses the in-flight and completed lookup',
    () async {
      var calls = 0;
      final service = LyricsService(
        _mockDio((request) {
          calls++;
          expect(request.path, 'https://lrclib.net/api/get');
          expect(request.queryParameters, {
            'track_name': 'Đường Về',
            'artist_name': 'An',
            'duration': 225,
          });
          return (
            200,
            {'syncedLyrics': '[01:23.45] Lời thử\n[01:35.004] Dòng tiếp theo'},
          );
        }),
      );

      final results = await Future.wait([
        service.load(_song),
        service.load(_song),
      ]);
      expect(
        results.first!.synced.first.timestamp,
        const Duration(milliseconds: 83450),
      );
      expect(
        results.first!.synced.last.timestamp,
        const Duration(milliseconds: 95004),
      );
      expect(LrcParser.activeIndexAt(results.first!.synced, Duration.zero), -1);
      expect(results.first!.synced.first.text, 'Lời thử');
      expect(await service.load(_song), same(results.first));
      expect(calls, 1);
    },
  );

  test(
    'falls back on 404 and prefers the matching artist and duration',
    () async {
      final paths = <String>[];
      final service = LyricsService(
        _mockDio((request) {
          paths.add(request.uri.path);
          if (request.uri.path == '/api/get') return (404, {});
          expect(request.queryParameters['q'], 'Đường Về An');
          return (
            200,
            [
              {
                'trackName': 'Đường Về Nhà',
                'artistName': 'An',
                'duration': 225,
                'syncedLyrics': '[00:10.00] Sai bài',
              },
              {
                'trackName': 'Đường Về',
                'artistName': 'Khác',
                'duration': 280,
                'syncedLyrics': '[00:10.00] Sai bản thu',
              },
              {
                'trackName': 'Đường Về',
                'artistName': 'An',
                'duration': 227,
                'plainLyrics': 'Lời dạng văn bản',
              },
            ],
          );
        }),
      );
      final lyrics = await service.load(_song);
      expect(paths, ['/api/get', '/api/search']);
      expect(lyrics!.synced, isEmpty);
      expect(lyrics.plain, 'Lời dạng văn bản');
    },
  );

  test(
    'matches a chapter label without using the mix uploader as artist',
    () async {
      final service = LyricsService(
        _mockDio((request) {
          expect(request.uri.path, '/api/search');
          expect(request.queryParameters['q'], 'An Đường Về');
          return (
            200,
            [
              {
                'trackName': 'Đường Về',
                'artistName': 'Khác',
                'syncedLyrics': '[00:10.00] Sai bài',
              },
              {
                'trackName': 'Đường Về',
                'artistName': 'An',
                'syncedLyrics': '[00:15.00] Đúng bài',
              },
            ],
          );
        }),
      );
      final lyrics = await service.load((
        title: 'An - Đường Về',
        artist: '',
        duration: null,
        embeddedLrc: null,
      ));
      expect(lyrics!.synced.single.text, 'Đúng bài');
      expect(lyrics.artistName, 'An');
    },
  );

  test('evicts a cached miss so the user can retry', () async {
    var calls = 0;
    final service = LyricsService(
      _mockDio((request) {
        calls++;
        if (calls == 1) return (404, {});
        if (calls == 2) return (200, []);
        return (200, {'plainLyrics': 'Lời mới'});
      }),
    );

    expect(await service.load(_song), isNull);
    expect(await service.load(_song), isNull);
    expect(calls, 2);
    service.evict(_song);
    expect((await service.load(_song))?.plain, 'Lời mới');
    expect(calls, 3);
  });
}
