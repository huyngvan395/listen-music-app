import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/data/curated_catalog.dart';
import 'package:listen_music_app/core/data/lyrics_aligner.dart';
import 'package:listen_music_app/core/data/lyrics_service.dart';
import 'package:listen_music_app/core/data/soundcloud_service.dart';
import 'package:listen_music_app/core/models/track.dart';

const _host = 'https://wave.sndcdn.com';
final _random = Random(7);
final _levels = [for (var i = 0; i < 900; i++) 40 + _random.nextDouble() * 90];

double _song(double seconds) {
  final p = (seconds * 3).clamp(0.0, _levels.length - 2.0);
  final i = p.floor();
  return _levels[i] + (_levels[i + 1] - _levels[i]) * (p - i);
}

List<double> _wave(double Function(double) at, int seconds) => [
  for (var i = 0; i < 1800; i++) at((i + 0.5) * seconds / 1800),
];

Recording _recording(String title, int seconds, String wave) => (
  title: title,
  duration: Duration(seconds: seconds),
  waveformUrl: '$_host/$wave.json',
);

LyricsService _service(List<Recording> recordings, {List<String>? searches}) {
  final dio = Dio();
  addTearDown(() => dio.close(force: true));
  final waves = {
    '/playing.json': _wave((t) => t < 15 ? 5 : _song(t - 15), 215),
    '/original.json': _wave(_song, 200),
    '/cover.json': _wave((t) => _song(t + 40), 200),
  };
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        final data = switch (request.uri) {
          Uri(host: 'wave.sndcdn.com', :final path) => {'samples': waves[path]},
          Uri(host: 'lrclib.net', path: '/api/search') => [
            {
              'trackName': 'Đường Về Nhà',
              'artistName': 'An',
              'duration': 200,
              'syncedLyrics': '[00:10.00] Câu đường một\n[01:40.00] Câu đường hai',
            },
          ],
          _ => null,
        };
        handler.resolve(
          Response(requestOptions: request, statusCode: 200, data: data),
        );
      },
    ),
  );
  return LyricsService(
    dio,
    aligner: LyricsAligner(dio, (query) async {
      searches?.add(query);
      return recordings;
    }),
  );
}

LyricsRequest _request({int seconds = 215, String title = 'Đường Về Nhà - An'}) =>
    (
      title: title,
      artist: 'An',
      duration: Duration(seconds: seconds),
      waveformUrl: '$_host/playing.json',
    );

void main() {
  test('shifts lyrics onto a recording with a longer intro', () async {
    final service = _service([
      _recording('Đường Về Nhà', 215, 'playing'),
      _recording('Đường Về Nhà - An', 200, 'original'),
    ]);
    final lyrics = (await service.load(_request()))!;
    expect(lyrics.timing, LyricsTiming.aligned);
    expect(lyrics.synced.first.timestamp.inMilliseconds, closeTo(25000, 150));
    expect(lyrics.synced.last.timestamp.inMilliseconds, closeTo(115000, 150));
  });

  test('does not trust a cover that happens to have the same length', () async {
    final service = _service([
      _recording('Đường Về Nhà (Cover)', 200, 'cover'),
    ]);
    final lyrics = (await service.load(_request()))!;
    expect(lyrics.timing, LyricsTiming.unverified);
    expect(lyrics.synced.first.timestamp, const Duration(seconds: 10));
  });

  test('uses lyrics of the same length without searching recordings', () async {
    final searches = <String>[];
    final service = _service(const [], searches: searches);
    final lyrics = (await service.load(_request(seconds: 200)))!;
    expect(lyrics.timing, LyricsTiming.matched);
    expect(searches, isEmpty);
  });

  test('ignores invented lyrics saved by earlier versions', () {
    final json = CuratedCatalog.tracks.first.toJson()
      ..['lrcLyrics'] = '[00:02.00]Lời không có thật';
    expect(Track.fromJson(json).toJson(), isNot(contains('lrcLyrics')));
  });
}
