import 'dart:async';

import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'track.dart';

class ResolvedAudio {
  final Track track;
  final Uri url;
  final bool isHls;
  final Map<String, String> headers;
  final StreamInfo? youtubeStream;

  const ResolvedAudio({
    required this.track,
    required this.url,
    this.isHls = false,
    this.headers = const {},
    this.youtubeStream,
  });
}

class AudioStreamFailure implements Exception {
  final String detail;
  final int? statusCode;

  const AudioStreamFailure(this.detail) : statusCode = null;
  AudioStreamFailure.http(int status) : detail = '$status', statusCode = status;

  factory AudioStreamFailure.from(Object error) {
    if (error is AudioStreamFailure) return error;
    if (error is TimeoutException) return const AudioStreamFailure('Timeout');
    final code = RegExp(
      r'\b(?:HTTP(?: status)?|code|returned)\s*[:=]?\s*([45]\d{2})\b',
      caseSensitive: false,
    ).firstMatch(error.toString())?[1];
    return code == null
        ? const AudioStreamFailure('Audio source error')
        : AudioStreamFailure.http(int.parse(code));
  }

  @override
  String toString() => detail;
}
