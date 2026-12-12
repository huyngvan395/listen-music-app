import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:listen_music_app/core/audio/youtube_stream_audio_source.dart';
import 'package:listen_music_app/core/data/full_audio_resolver.dart';
import 'package:listen_music_app/core/data/remote_music_service.dart';
import 'package:listen_music_app/core/models/resolved_audio.dart';
import 'package:listen_music_app/core/models/track.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

const _length = 4500000;
const _agent = 'manifest-audio-client/1.0';

StreamInfo _fixture() => AudioOnlyStreamInfo.fromJson({
  'videoId': VideoId('abcdefghijk').toJson(),
  'tag': 140,
  'url': 'https://media.googlevideo.com/videoplayback?sig=a%2Bb%3D&range=5-9',
  'container': StreamContainer.mp4.toJson(),
  'size': const FileSize(_length).toJson(),
  'bitrate': const Bitrate(128000).toJson(),
  'audioCodec': 'mp4a.40.2',
  'qualityLabel': 'AUDIO_QUALITY_MEDIUM',
  'fragments': [],
  'codec': 'audio/mp4; codecs="mp4a.40.2"',
});

class _RecordingClient extends http.BaseClient {
  final _client = http.Client();
  final hits = <(String?, int)>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.headers['range'], isNull);
    final response = await _client.send(request);
    hits.add((request.url.queryParameters['range'], response.statusCode));
    return response;
  }

  @override
  void close() => _client.close();
}

void main() {
  test(
    'reads the beginning and byte 500000 using HTTP 200 and query ranges',
    () async {
      final requests = <http.Request>[];
      final source = YoutubeStreamAudioSource(
        streamInfo: _fixture(),
        headers: const {'user-agent': _agent},
        client: MockClient((request) async {
          requests.add(request);
          final range = request.url.queryParameters['range']!
              .split('-')
              .map(int.parse)
              .toList();
          final size = range[1] - range[0] + 1;
          return http.Response.bytes(
            Uint8List.fromList(
              List.generate(size, (i) => (range[0] + i) % 256),
            ),
            200,
            headers: {'content-length': '$size'},
          );
        }),
      );
      addTearDown(source.close);

      final beginning = await source.request(0, 4);
      final middle = await source.request(500000, 500004);
      expect(beginning.sourceLength, _length);
      expect(beginning.contentLength, 4);
      expect(beginning.contentType, 'audio/mp4');
      expect(await beginning.stream.expand((b) => b).toList(), [0, 1, 2, 3]);
      expect(middle.offset, 500000);
      expect(await middle.stream.expand((b) => b).toList(), [32, 33, 34, 35]);
      expect(requests.map((r) => r.url.queryParameters['range']), [
        '0-3',
        '500000-500003',
      ]);
      expect(requests.every((r) => r.headers['range'] == null), isTrue);
      expect(requests.every((r) => r.headers['user-agent'] == _agent), isTrue);
      expect(requests.first.url.query, contains('sig=a%2Bb%3D'));
    },
  );

  test(
    'splits a full read into contiguous chunks and preserves full length',
    () async {
      final ranges = <String>[];
      final source = YoutubeStreamAudioSource(
        streamInfo: _fixture(),
        headers: const {},
        client: MockClient((request) async {
          final range = request.url.queryParameters['range']!;
          ranges.add(range);
          final endpoints = range.split('-').map(int.parse).toList();
          final size = endpoints[1] - endpoints[0] + 1;
          return http.Response.bytes(
            Uint8List(size),
            206,
            headers: {
              'content-range': 'bytes ${endpoints[0]}-${endpoints[1]}/$_length',
              'content-length': '$size',
            },
          );
        }),
      );
      addTearDown(source.close);

      final full = await source.request();
      expect(full.offset, isNull);
      expect(full.sourceLength, isNull);
      expect(full.contentLength, _length);
      expect(
        await full.stream.fold(0, (total, bytes) => total + bytes.length),
        _length,
      );
      expect(ranges, ['0-2097151', '2097152-4194303', '4194304-4499999']);
    },
  );

  test('keeps the CDN status and rejects truncated content', () async {
    var requestNumber = 0;
    final failures = <String>[];
    final source = YoutubeStreamAudioSource(
      streamInfo: _fixture(),
      headers: const {},
      onFailure: (failure) => failures.add(failure.detail),
      client: MockClient.streaming((_, _) async {
        requestNumber++;
        return requestNumber == 1
            ? http.StreamedResponse(const Stream.empty(), 403)
            : http.StreamedResponse(Stream.value([1]), 200);
      }),
    );
    addTearDown(source.close);

    await expectLater(
      (await source.request(500000, 500004)).stream.drain<void>(),
      throwsA(
        isA<AudioStreamFailure>().having((e) => e.statusCode, 'status', 403),
      ),
    );
    await expectLater(
      (await source.request(500000, 500004)).stream.drain<void>(),
      throwsA(
        isA<AudioStreamFailure>().having(
          (e) => e.detail,
          'detail',
          'Incomplete stream',
        ),
      ),
    );
    expect(failures, ['403', 'Incomplete stream']);
  });

  test('reduces the chunk size after a 403 on a large interval', () async {
    final ranges = <String>[];
    final source = YoutubeStreamAudioSource(
      streamInfo: _fixture(),
      headers: const {},
      client: MockClient((request) async {
        final range = request.url.queryParameters['range']!;
        ranges.add(range);
        final endpoints = range.split('-').map(int.parse).toList();
        final length = endpoints[1] - endpoints[0] + 1;
        if (length > 1048576) return http.Response('', 403);
        return http.Response.bytes(Uint8List(length), 200);
      }),
    );
    addTearDown(source.close);

    final response = await source.request(0, 2200000);
    expect(
      await response.stream.fold(0, (sum, bytes) => sum + bytes.length),
      2200000,
    );
    expect(ranges, [
      '0-2097151',
      '0-1048575',
      '1048576-2097151',
      '2097152-2199999',
    ]);
  });

  test(
    'preflight rejects a 403 at 1.5 MB before offering the stream',
    () async {
      final ranges = <String>[];
      final source = YoutubeStreamAudioSource(
        streamInfo: _fixture(),
        headers: const {},
        client: MockClient((request) async {
          final range = request.url.queryParameters['range']!;
          ranges.add(range);
          return http.Response('', 403);
        }),
      );
      addTearDown(source.close);

      await expectLater(
        source.verifyPlayback(),
        throwsA(
          isA<AudioStreamFailure>().having((e) => e.statusCode, 'status', 403),
        ),
      );
      expect(ranges, ['1500000-1504095']);
    },
  );

  test('preflight verifies both 1.5 MB and the last 4096 bytes', () async {
    final ranges = <String>[];
    final source = YoutubeStreamAudioSource(
      streamInfo: _fixture(),
      headers: const {},
      client: MockClient((request) async {
        ranges.add(request.url.queryParameters['range']!);
        return http.Response.bytes(Uint8List(4096), 200);
      }),
    );
    addTearDown(source.close);

    await source.verifyPlayback();
    expect(ranges, ['1500000-1504095', '4495904-4499999']);
  });

  test(
    'reads live YouTube audio at offsets 0 and 500000',
    () => _checkLive(fullTrack: false),
    skip: !const bool.fromEnvironment('RUN_YOUTUBE_LIVE_TESTS'),
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'reads over 2 MB or three HLS segments from live YouTube',
    () => _checkLive(fullTrack: true),
    skip: !const bool.fromEnvironment('RUN_YOUTUBE_FULL_STREAM_TEST'),
    timeout: const Timeout(Duration(seconds: 90)),
  );
}

Future<void> _checkLive({required bool fullTrack}) async {
  final dio = Dio();
  addTearDown(() => dio.close(force: true));
  final resolver = FullAudioResolver(RemoteMusicService(dio));
  const track = Track(
    id: 'ytm_L9igl6Q7LM4',
    videoId: 'L9igl6Q7LM4',
    title: 'SUPERCAR',
    artist: 'Sơn Tùng M-TP',
    album: '',
    coverUrl: '',
    audioUrl: '',
    duration: Duration(seconds: 155),
    genre: MusicGenre.vPop,
    source: 'YouTube Music',
  );
  final attempts = <String>[];
  try {
    await for (final audio in resolver.resolve(track)) {
      final info = audio.youtubeStream;
      if (info == null) {
        try {
          if (audio.isHls) {
            await _checkHls(audio);
          } else {
            await _checkProxyBytes(audio, fullTrack: fullTrack);
          }
          return;
        } catch (error) {
          attempts.add('${audio.url.host}: ${AudioStreamFailure.from(error)}');
          continue;
        }
      }
      if (info.size.totalBytes < (fullTrack ? 2000001 : 504096)) continue;
      final client = _RecordingClient();
      final source = YoutubeStreamAudioSource(
        streamInfo: info,
        headers: audio.headers,
        client: client,
      );
      try {
        for (final offset in [0, 500000]) {
          final response = await source.request(offset, offset + 4096);
          final bytes = await response.stream.expand((bytes) => bytes).toList();
          expect(bytes, hasLength(4096));
          if (offset == 0 && response.contentType == 'audio/mp4') {
            expect(String.fromCharCodes(bytes.sublist(4, 8)), 'ftyp');
          }
          if (offset == 0 && response.contentType == 'audio/webm') {
            expect(bytes.take(4), [0x1a, 0x45, 0xdf, 0xa3]);
          }
        }
        if (fullTrack) {
          final response = await source.request();
          final size = await response.stream.fold(
            0,
            (sum, bytes) => sum + bytes.length,
          );
          expect(size, info.size.totalBytes);
          expect(size, greaterThan(2000000));
        }
        expect(
          client.hits.map((hit) => hit.$2).take(2),
          everyElement(anyOf(200, 206)),
        );
        // ignore: avoid_print
        print('SUPERCAR live byte ranges: ${client.hits}');
        return;
      } catch (error) {
        attempts.add(
          'itag ${info.tag}: ${client.hits}, ${AudioStreamFailure.from(error)}',
        );
      } finally {
        source.close();
      }
    }
  } on AudioStreamFailure catch (error) {
    attempts.add('$error');
  }
  fail(
    'No live source passed the requested verification. ${attempts.join('; ')}',
  );
}

Future<void> _checkHls(ResolvedAudio audio) async {
  final client = http.Client();
  try {
    final master = await client
        .get(audio.url, headers: audio.headers)
        .timeout(const Duration(seconds: 10));
    if (master.statusCode != 200) {
      throw AudioStreamFailure.http(master.statusCode);
    }
    expect(master.body.trimLeft(), startsWith('#EXTM3U'));
    var playlist = master.body.split('\n').map((line) => line.trim()).toList();
    var base = audio.url;
    if (playlist.any((line) => line.startsWith('#EXT-X-STREAM-INF'))) {
      final audioGroup = playlist
          .where(
            (line) =>
                line.startsWith('#EXT-X-MEDIA') && line.contains('TYPE=AUDIO'),
          )
          .firstOrNull;
      final variant =
          RegExp(r'URI="([^"]+)"').firstMatch(audioGroup ?? '')?.group(1) ??
          playlist.firstWhere(
            (line) => line.isNotEmpty && !line.startsWith('#'),
          );
      base = base.resolve(variant);
      final reply = await client
          .get(base, headers: audio.headers)
          .timeout(const Duration(seconds: 10));
      if (reply.statusCode != 200) {
        throw AudioStreamFailure.http(reply.statusCode);
      }
      playlist = reply.body.split('\n').map((line) => line.trim()).toList();
    }
    final segments = playlist
        .where((line) => line.isNotEmpty && !line.startsWith('#'))
        .take(3);
    expect(segments, hasLength(3));
    for (final segment in segments) {
      final reply = await client
          .get(base.resolve(segment), headers: audio.headers)
          .timeout(const Duration(seconds: 10));
      if (reply.statusCode != 200) {
        throw AudioStreamFailure.http(reply.statusCode);
      }
      expect(reply.bodyBytes, isNotEmpty);
    }
    // ignore: avoid_print
    print(
      'SUPERCAR live HLS: playlist and 3 consecutive segments returned HTTP 200.',
    );
  } finally {
    client.close();
  }
}

Future<void> _checkProxyBytes(
  ResolvedAudio audio, {
  required bool fullTrack,
}) async {
  final client = http.Client();
  try {
    final reply = await client
        .get(
          audio.url,
          headers: {
            'Range': fullTrack ? 'bytes=0-2000000' : 'bytes=500000-504095',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (reply.statusCode != 206) {
      throw AudioStreamFailure.http(reply.statusCode);
    }
    expect(reply.bodyBytes, hasLength(fullTrack ? 2000001 : 4096));
    // ignore: avoid_print
    print(
      'SUPERCAR live proxy: ${reply.bodyBytes.length} bytes returned HTTP 206.',
    );
  } finally {
    client.close();
  }
}
