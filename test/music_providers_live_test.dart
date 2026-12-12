import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/data/audius_service.dart';
import 'package:listen_music_app/core/data/full_audio_resolver.dart';
import 'package:listen_music_app/core/data/soundcloud_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _runLive = bool.fromEnvironment('RUN_MUSIC_LIVE_TESTS');

class _LiveHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SoundCloud plays full Vietnamese and international tracks over HTTP 200',
    () => HttpOverrides.runWithHttpOverrides(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final dio = _liveDio();
      final snipped = <String, bool?>{};
      dio.interceptors.add(
        InterceptorsWrapper(
          onResponse: (response, handler) {
            if (response.requestOptions.uri.path == '/search/tracks') {
              final items = response.data['collection'] as List;
              for (final item in items) {
                for (final transcoding
                    in item['media']?['transcodings'] ?? []) {
                  snipped[transcoding['url'] as String] =
                      transcoding['snipped'] as bool?;
                }
              }
            }
            handler.next(response);
          },
        ),
      );
      final service = SoundCloudService(dio, prefs);
      final resolver = FullAudioResolver(service, AudiusService(dio));
      expect(await service.getClientId(), matches(r'^[a-zA-Z0-9]{32}$'));
      // ignore: avoid_print
      print('SoundCloud client_id discovered and cached (32 characters).');

      for (final query in ['Hà Nhi', 'Daft Punk']) {
        final page = await service.searchTracks(query);
        final track = page.tracks.firstWhere(
          (track) => track.duration > const Duration(minutes: 2),
        );
        final audio = await resolver.resolve(track).first;
        final endpoint = audio.isHls
            ? track.hlsTranscodingUrl
            : track.transcodingUrl;
        expect(snipped[endpoint], isFalse);
        final detail = audio.isHls
            ? await _readHls(dio, audio.url)
            : 'progressive audio HTTP ${await _readAudio(dio, audio.url)}';
        // ignore: avoid_print
        print(
          '$query | ${track.title} | ${track.duration.inSeconds}s | snipped=false | $detail',
        );
      }
    }, _LiveHttpOverrides()),
    skip: !_runLive,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'Audius returns full Lo-fi streams and trending tracks',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final dio = _liveDio();
      final service = AudiusService(dio);
      final page = await service.searchTracks(
        'Night Rain',
        lofiCategory: 'Night Rain',
      );
      final track = page.tracks.firstWhere(
        (track) => track.duration > const Duration(minutes: 2),
      );
      final uri = await service.streamUrls(track).first;
      final status = await _readAudio(dio, uri);
      final trending = await service.trendingTracks();
      expect(trending, isNotEmpty);
      // ignore: avoid_print
      print(
        'Audius | ${track.title} | ${track.duration.inSeconds}s | audio HTTP $status | ${trending.length} trending tracks',
      );
    }, _LiveHttpOverrides()),
    skip: !_runLive,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Dio _liveDio() {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ),
  );
  addTearDown(() => dio.close(force: true));
  return dio;
}

Future<String> _readHls(Dio dio, Uri uri) async {
  final response = await dio.getUri<String>(
    uri,
    options: Options(responseType: ResponseType.plain),
  );
  expect(response.statusCode, 200);
  final lines = response.data!.split('\n').map((line) => line.trim()).toList();
  expect(lines, contains('#EXTM3U'));
  expect(lines, contains('#EXT-X-ENDLIST'));
  final seconds = lines
      .where((line) => line.startsWith('#EXTINF:'))
      .map((line) => double.parse(line.substring(8).split(',').first))
      .fold(0.0, (sum, value) => sum + value);
  expect(seconds, greaterThan(120));
  final segments = lines.where(
    (line) => line.isNotEmpty && !line.startsWith('#'),
  );
  final statuses = await Future.wait([
    _readAudio(dio, uri.resolve(segments.first)),
    _readAudio(dio, uri.resolve(segments.last)),
  ]);
  return 'HLS ${seconds.toStringAsFixed(1)}s | manifest HTTP ${response.statusCode} | '
      'first/last segments HTTP ${statuses.join('/')}';
}

Future<int> _readAudio(Dio dio, Uri uri) async {
  final response = await dio.getUri<ResponseBody>(
    uri,
    options: Options(responseType: ResponseType.stream),
  );
  expect(response.statusCode, 200);
  expect(await response.data!.stream.first, isNotEmpty);
  return response.statusCode!;
}
