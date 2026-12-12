import 'dart:async';

import 'package:dio/dio.dart';

import 'track.dart';

class ResolvedAudio {
  final Track track;
  final Uri url;
  final bool isHls;

  const ResolvedAudio({
    required this.track,
    required this.url,
    this.isHls = false,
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
    if (error case DioException(
      response: Response(statusCode: final int status),
    )) {
      return AudioStreamFailure.http(status);
    }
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
