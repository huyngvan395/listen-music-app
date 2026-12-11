import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/resolved_audio.dart';
import '../models/track.dart';
import '../utils/vietnamese_normalizer.dart';
import 'remote_music_service.dart';

class FullAudioResolver {
  static const timeout = Duration(seconds: 6);
  static const _youtubeBudget = Duration(milliseconds: 2500);
  static const _pipedHostBudget = Duration(milliseconds: 600);
  static const _audiusBudget = Duration(milliseconds: 1400);
  static const _pipedServers = [
    'https://pipedapi.kavin.rocks',
    'https://api.piped.private.coffee',
    'https://pipedapi.adminforge.de',
  ];

  final Dio _dio;
  final RemoteMusicService _remote;
  final Future<Uri?> Function(Track)? _youtubeLookup;
  final _cache = <String, ({ResolvedAudio audio, DateTime expires})>{};

  FullAudioResolver(
    this._dio,
    this._remote, {
    Future<Uri?> Function(Track)? youtubeLookup,
  }) : _youtubeLookup = youtubeLookup;

  Future<ResolvedAudio?> resolve(
    Track track, {
    bool fullOnly = false,
    Uri? rejectedUrl,
  }) async {
    final direct = Track.audioUri(track.audioUrl);
    if (!track.needsFullAudio && direct != null && direct != rejectedUrl) {
      return ResolvedAudio(url: direct, isFullTrack: true);
    }

    final cached = _cache[track.id];
    if (cached != null) {
      if (cached.audio.url != rejectedUrl &&
          cached.expires.isAfter(DateTime.now())) {
        return cached.audio;
      }
      _cache.remove(track.id);
    }

    final preview = fullOnly ? null : _remote.findPreview(track);
    ResolvedAudio? fallback(Uri? uri) =>
        uri == null ? null : ResolvedAudio(url: uri, isFullTrack: false);

    final deadline = Stopwatch()..start();
    final full = await _findFull(
      track,
      rejectedUrl,
    ).timeout(timeout, onTimeout: () => null);
    if (full != null) {
      final audio = ResolvedAudio(url: full, isFullTrack: true);
      final expirySeconds = int.tryParse(full.queryParameters['expire'] ?? '');
      final refreshAt = DateTime.now().add(const Duration(minutes: 10));
      final expires = expirySeconds == null
          ? refreshAt
          : DateTime.fromMillisecondsSinceEpoch(
              (expirySeconds - 30).clamp(
                    0,
                    refreshAt.millisecondsSinceEpoch ~/ 1000,
                  ) *
                  1000,
            );
      if (_cache.length >= 128) _cache.remove(_cache.keys.first);
      _cache[track.id] = (audio: audio, expires: expires);
      return audio;
    }
    if (preview == null) return null;
    return fallback(
      await preview.timeout(
        timeout - deadline.elapsed,
        onTimeout: () => track.previewUri,
      ),
    );
  }

  Future<Uri?> _findFull(Track track, Uri? rejected) async {
    final youtube = await _trySource(
      () => (_youtubeLookup ?? _fromYoutube)(track).timeout(_youtubeBudget),
      rejected,
    );
    if (youtube != null) return youtube;

    for (final server in _pipedServers) {
      final url = await _trySource(
        () => _withNetworkBudget(
          _pipedHostBudget,
          (token) => _fromPiped(server, track, token),
        ),
        rejected,
      );
      if (url != null) return url;
    }

    return _trySource(
      () => _withNetworkBudget(
        _audiusBudget,
        (token) => _remote.findAudiusFullAudio(track, token),
      ),
      rejected,
    );
  }

  Future<Uri?> _trySource(
    Future<Uri?> Function() resolve,
    Uri? rejected,
  ) async {
    try {
      final uri = await resolve();
      return uri != rejected ? uri : null;
    } catch (_) {
      return null;
    }
  }

  Future<Uri?> _withNetworkBudget(
    Duration budget,
    Future<Uri?> Function(CancelToken) request,
  ) async {
    final token = CancelToken();
    try {
      return await request(token).timeout(budget, onTimeout: () => null);
    } finally {
      token.cancel();
    }
  }

  Future<Uri?> _fromYoutube(Track track) async {
    if (kIsWeb) return null;
    final youtube = YoutubeExplode();
    final elapsed = Stopwatch()..start();
    try {
      final query = '${track.title} ${track.artist}';
      final videos = await youtube.search.search(query).timeout(_youtubeBudget);
      for (final video in videos) {
        if (!_matches(track, video.title, video.author, video.duration)) {
          continue;
        }
        final remaining = _youtubeBudget - elapsed.elapsed;
        if (remaining <= Duration.zero) break;
        try {
          final manifest = await youtube.videos.streamsClient
              .getManifest(
                video.id,
                ytClients: [
                  YoutubeApiClient.ios,
                  YoutubeApiClient.androidVr,
                  YoutubeApiClient.tv,
                ],
                requireWatchPage: false,
              )
              .timeout(remaining);
          if (manifest.audioOnly.isNotEmpty) {
            return manifest.audioOnly.withHighestBitrate().url;
          }
        } catch (_) {
          // Thử kết quả phù hợp tiếp theo trong ngân sách thời gian của nguồn.
        }
      }
      return null;
    } finally {
      youtube.close();
    }
  }

  Future<Uri?> _fromPiped(String server, Track track, CancelToken token) async {
    final search = await _dio.get<dynamic>(
      '$server/search',
      queryParameters: {
        'q': '${track.title} ${track.artist}',
        'filter': 'music_songs',
      },
      cancelToken: token,
    );
    final items = _asMap(search.data)?['items'];
    if (items is! List) return null;
    for (final item in items.whereType<Map<String, dynamic>>()) {
      final seconds = (item['duration'] as num?)?.toInt();
      if (!_matches(
        track,
        item['title']?.toString() ?? '',
        item['uploaderName']?.toString() ?? '',
        seconds == null ? null : Duration(seconds: seconds),
      )) {
        continue;
      }
      final videoId = Uri.tryParse(
        item['url']?.toString() ?? '',
      )?.queryParameters['v'];
      if (videoId == null || !RegExp(r'^[\w-]{11}$').hasMatch(videoId)) {
        continue;
      }
      final response = await _dio.get<dynamic>(
        '$server/streams/$videoId',
        cancelToken: token,
      );
      final streams = _asMap(response.data)?['audioStreams'];
      if (streams is! List) continue;
      Uri? best;
      var bestBitrate = -1;
      for (final stream in streams.whereType<Map<String, dynamic>>()) {
        final url = Track.audioUri(stream['url']?.toString() ?? '');
        final bitrate = (stream['bitrate'] as num?)?.toInt() ?? 0;
        if (url != null && bitrate > bestBitrate) {
          best = url;
          bestBitrate = bitrate;
        }
      }
      if (best != null) return best;
    }
    return null;
  }

  Map<String, dynamic>? _asMap(Object? data) {
    final json = data is String ? jsonDecode(data) : data;
    return json is Map<String, dynamic> ? json : null;
  }

  bool _matches(Track track, String title, String artist, Duration? duration) {
    final expectedTitle = VietnameseNormalizer.normalize(track.title);
    final expectedArtist = VietnameseNormalizer.normalize(track.artist);
    final videoTitle = VietnameseNormalizer.normalize(title);
    final uploader = VietnameseNormalizer.normalize(artist);
    final seconds = duration?.inSeconds ?? 0;
    if (seconds < 60 ||
        seconds > 600 ||
        expectedTitle.isEmpty ||
        expectedArtist.isEmpty) {
      return false;
    }
    if (!' $videoTitle '.contains(' $expectedTitle ') ||
        !' $videoTitle $uploader '.contains(' $expectedArtist ')) {
      return false;
    }

    const variants = [
      'cover',
      'karaoke',
      'reaction',
      'sped up',
      'slowed',
      'live',
      'remix',
    ];
    return !variants.any(
      (word) =>
          ' $videoTitle '.contains(' $word ') &&
          !' $expectedTitle '.contains(' $word '),
    );
  }
}
