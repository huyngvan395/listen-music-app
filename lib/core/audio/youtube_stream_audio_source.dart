import 'dart:async';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/resolved_audio.dart';

/// YouTube's byte range is inclusive. Keep the signed query parameters intact.
Uri youtubeByteRange(Uri url, int start, int endInclusive) {
  final query = url.query
      .split('&')
      .where((part) => part.isNotEmpty && part.split('=').first != 'range');
  return url.replace(query: [...query, 'range=$start-$endInclusive'].join('&'));
}

class YoutubeStreamAudioSource extends StreamAudioSource {
  static const _chunkSize = 2 * 1024 * 1024;
  static const _fallbackChunkSize = 1024 * 1024;
  static const _timeout = Duration(seconds: 6);
  static final _contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$');

  final StreamInfo streamInfo;
  final Map<String, String> _headers;
  final http.Client _client;
  final void Function(AudioStreamFailure)? onFailure;
  AudioStreamFailure? lastFailure;
  bool _closed = false;
  int _preferredChunkSize = _chunkSize;

  YoutubeStreamAudioSource({
    required this.streamInfo,
    required Map<String, String> headers,
    this.onFailure,
    http.Client? client,
  }) : _headers = Map.unmodifiable({
         for (final header in headers.entries)
           if (header.key.toLowerCase() != 'range') header.key: header.value,
         'Accept-Encoding': 'identity',
       }),
       _client = client ?? http.Client();

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final length = streamInfo.size.totalBytes;
    final offset = start ?? 0;
    final limit = min(end ?? length, length);
    if (offset < 0 || offset >= limit) {
      throw RangeError('Invalid audio byte interval');
    }

    return StreamAudioResponse(
      sourceLength: start == null ? null : length,
      contentLength: limit - offset,
      offset: start,
      stream: _read(offset, limit),
      contentType: streamInfo.codec.mimeType,
    );
  }

  Future<void> verifyPlayback() async {
    final length = streamInfo.size.totalBytes;
    final tail = max(0, length - 4096);
    for (final start in {min(1500000, tail), tail}) {
      final response = await request(start, min(start + 4096, length));
      await response.stream.drain<void>();
    }
  }

  Stream<List<int>> _read(int offset, int limit) async* {
    try {
      for (var start = offset; start < limit;) {
        if (_closed) return;
        final end = min(start + _preferredChunkSize, limit);
        final request = http.Request(
          'GET',
          youtubeByteRange(streamInfo.url, start, end - 1),
        )..headers.addAll(_headers);
        final response = await _client.send(request).timeout(_timeout);
        if (response.statusCode != 200 && response.statusCode != 206) {
          await response.stream.listen((_) {}).cancel();
          if (response.statusCode == 403 && end - start > _fallbackChunkSize) {
            _preferredChunkSize = _fallbackChunkSize;
            continue;
          }
          throw AudioStreamFailure.http(response.statusCode);
        }

        final rangeHeader = response.headers['content-range'];
        final range = rangeHeader == null
            ? null
            : _contentRange.firstMatch(rangeHeader);
        final expected = end - start;
        if ((response.contentLength != null &&
                response.contentLength != expected) ||
            (rangeHeader != null &&
                (range == null ||
                    int.parse(range[1]!) != start ||
                    int.parse(range[2]!) != end - 1 ||
                    (range[3] != '*' &&
                        int.parse(range[3]!) != streamInfo.size.totalBytes))) ||
            (response.statusCode == 206 && range == null)) {
          await response.stream.listen((_) {}).cancel();
          throw const AudioStreamFailure('Invalid byte range');
        }

        var delivered = 0;
        await for (final chunk in response.stream.timeout(_timeout)) {
          if (_closed) return;
          delivered += chunk.length;
          if (delivered > expected) {
            throw const AudioStreamFailure('Invalid byte range');
          }
          yield chunk;
        }
        if (delivered != expected) {
          throw const AudioStreamFailure('Incomplete stream');
        }
        start = end;
      }
    } catch (error) {
      if (_closed) return;
      final failure = AudioStreamFailure.from(error);
      lastFailure = failure;
      onFailure?.call(failure);
      throw failure;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _client.close();
  }
}
