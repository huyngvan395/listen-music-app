import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/lyric_line.dart';
import '../utils/lrc_parser.dart';
import '../utils/track_metadata_cleaner.dart';
import '../utils/vietnamese_normalizer.dart';

typedef LyricsRequest = ({
  String title,
  String artist,
  Duration? duration,
  String? embeddedLrc,
});

class SongLyrics {
  final List<LyricLine> synced;
  final String? plain;

  const SongLyrics({this.synced = const [], this.plain});
}

class LyricsService {
  static const _webApiBase = String.fromEnvironment('WEB_API_BASE_URL');
  static const _lrclib = 'lrclib.net';
  static const _netease = 'music.163.com';

  final Dio _dio;
  final _cache = <LyricsRequest, Future<SongLyrics?>>{};
  DateTime? _lrclibRetryAfter;

  LyricsService(this._dio);

  Future<SongLyrics?> load(LyricsRequest request) =>
      _cache.putIfAbsent(request, () => _load(request));

  void evict(LyricsRequest request) => _cache.remove(request);

  Future<SongLyrics?> _load(LyricsRequest request) async {
    final embedded = LrcParser.parse(request.embeddedLrc);
    if (embedded.isNotEmpty) return SongLyrics(synced: embedded);

    final meta = TrackMetadataCleaner.parseTrackMeta(
      request.title,
      request.artist,
    );
    if (meta.title.isEmpty) return null;
    final duration = request.duration?.inSeconds ?? 0;
    final seconds = duration > 0 && duration <= 3600 ? duration : null;
    SongLyrics? plainFallback;

    for (final credit in meta.credits) {
      if (credit.artist.isEmpty) continue;
      final response = await _get(
        Uri.https(_lrclib, '/api/get', {
          'track_name': credit.title,
          'artist_name': credit.artist,
          if (seconds != null) 'duration': '$seconds',
        }),
      );
      if (response is! Map) continue;
      final lyrics = _parseLrclib(response);
      if (lyrics?.synced.isNotEmpty == true) return lyrics;
      plainFallback ??= lyrics;
    }

    final queries = {
      for (final credit in meta.credits)
        if (credit.artist.isNotEmpty) '${credit.title} ${credit.artist}',
      for (final credit in meta.credits) credit.title,
    };
    for (final query in queries) {
      final response = await _get(
        Uri.https(_lrclib, '/api/search', {'q': query}),
      );
      if (response is! List) continue;
      final lyrics = _bestLrclib(response, meta, seconds);
      if (lyrics?.synced.isNotEmpty == true) return lyrics;
      plainFallback ??= lyrics;
    }

    final neteaseLyrics = await _fromNetEase(queries, meta, seconds);
    if (neteaseLyrics != null) return neteaseLyrics;
    if (plainFallback != null) return plainFallback;

    for (final credit in meta.credits) {
      if (credit.artist.isEmpty) continue;
      final url = kIsWeb
          ? _proxy({
              'provider': 'ovh',
              'artist': credit.artist,
              'title': credit.title,
            })
          : Uri(
              scheme: 'https',
              host: 'api.lyrics.ovh',
              pathSegments: ['v1', credit.artist, credit.title],
            );
      final response = await _get(url);
      final plain = response is Map ? _text(response['lyrics']) : null;
      if (plain != null) return SongLyrics(plain: plain);
    }
    return null;
  }

  SongLyrics? _bestLrclib(List results, CleanedTrackMeta meta, int? seconds) {
    SongLyrics? best;
    var bestScore = -1.0;
    for (final record in results.whereType<Map>()) {
      final score = _matchScore(
        meta,
        record['trackName'] ?? record['name'],
        record['artistName'],
        record['duration'],
        seconds,
      );
      if (score == null) continue;
      final lyrics = _parseLrclib(record);
      if (lyrics == null) continue;
      final ranked = score + (lyrics.synced.isNotEmpty ? 20 : 0);
      if (ranked > bestScore) {
        best = lyrics;
        bestScore = ranked;
      }
    }
    return best;
  }

  Future<SongLyrics?> _fromNetEase(
    Set<String> queries,
    CleanedTrackMeta meta,
    int? seconds,
  ) async {
    final requested = <String>{};
    for (final query in queries) {
      final songs = await _searchNetEase(query);
      final ranked = <({String id, double score})>[];
      for (final song in songs.whereType<Map>()) {
        final id = song['id'];
        if (id is! int || id <= 0 || requested.contains('$id')) continue;
        final artists = song['artists'];
        final artist = artists is List
            ? artists
                  .whereType<Map>()
                  .map((artist) => _text(artist['name']))
                  .nonNulls
                  .join(' & ')
            : '';
        final duration = song['duration'];
        final score = _matchScore(
          meta,
          song['name'],
          artist,
          duration is num ? duration / 1000 : null,
          seconds,
        );
        if (score != null) ranked.add((id: '$id', score: score));
      }
      ranked.sort((a, b) => b.score.compareTo(a.score));
      for (final item in ranked.take(3)) {
        requested.add(item.id);
        final url = kIsWeb
            ? _proxy({'provider': 'netease', 'id': item.id})
            : Uri.https(_netease, '/api/song/lyric', {
                'id': item.id,
                'lv': '1',
                'kv': '1',
                'tv': '-1',
              });
        final response = await _get(url);
        final synced = response is Map && response['lrc'] is Map
            ? LrcParser.parse(_text(response['lrc']['lyric']))
            : const <LyricLine>[];
        if (synced.isNotEmpty) return SongLyrics(synced: synced);
      }
    }
    return null;
  }

  Future<List> _searchNetEase(String query) async {
    if (kIsWeb) {
      return _netEaseSongs(
        await _get(_proxy({'provider': 'netease', 'q': query})),
      );
    }
    final params = {'s': query, 'type': '1', 'limit': '5'};
    final response = await _get(
      Uri.https(_netease, '/api/search/get/web', params),
    );
    if (response == null) return const [];
    final songs = _netEaseSongs(response);
    if (songs.isNotEmpty) return songs;
    return _netEaseSongs(
      await _get(Uri.https(_netease, '/api/search/get', params)),
    );
  }

  List _netEaseSongs(Object? response) {
    final result = response is Map ? response['result'] : null;
    return result is Map && result['songs'] is List
        ? result['songs'] as List
        : const [];
  }

  double? _matchScore(
    CleanedTrackMeta meta,
    Object? title,
    Object? artist,
    Object? duration,
    int? seconds,
  ) {
    final rawTitle = _text(title) ?? '';
    final targetTitle = _normalizeTitle(rawTitle);
    if (targetTitle.isEmpty) return null;
    final targetArtist = _text(artist) ?? '';
    final delta = duration is num && seconds != null
        ? (duration - seconds).abs()
        : null;

    double? best;
    for (final credit in meta.credits) {
      final expected = _normalizeTitle(credit.title);
      final artistScore = VietnameseNormalizer.matchScore(
        credit.artist,
        targetArtist,
      );
      final exact = expected == targetTitle;
      if (!exact &&
          (artistScore < 0.8 ||
              (expected.length - targetTitle.length).abs() >
                  expected.length * 0.15 ||
              VietnameseNormalizer.matchScore(expected, targetTitle) < 0.85)) {
        continue;
      }
      final score =
          (exact ? 12.0 : 6.0) +
          artistScore * 4 +
          (delta == null ? 0.0 : 3 / (1 + delta / 12));
      if (best == null || score > best) best = score;
    }
    return best;
  }

  String _normalizeTitle(String input) {
    final cleaned = TrackMetadataCleaner.cleanText(input);
    return VietnameseNormalizer.normalize(cleaned.isEmpty ? input : cleaned);
  }

  SongLyrics? _parseLrclib(Map record) {
    final synced = LrcParser.parse(_text(record['syncedLyrics']));
    final plain = _text(record['plainLyrics']);
    return synced.isEmpty && plain == null
        ? null
        : SongLyrics(synced: synced, plain: plain);
  }

  String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  Uri _proxy(Map<String, String> params) {
    final base = _webApiBase.isEmpty ? Uri.base : Uri.parse(_webApiBase);
    return base.resolve('/api/lyrics').replace(queryParameters: params);
  }

  Future<Object?> _get(Uri url) async {
    final isLrclib = url.host == _lrclib;
    if (isLrclib && (_lrclibRetryAfter?.isAfter(DateTime.now()) ?? false)) {
      return null;
    }
    try {
      final response = await _dio.getUri<Object?>(
        url,
        options: Options(
          receiveTimeout: const Duration(seconds: 4),
          followRedirects: false,
          headers: {
            if (isLrclib)
              'Lrclib-Client':
                  'SoundWave/1.0.0 (https://github.com/huyngvan395/listen-music-app)',
            if (url.host == _netease) 'Referer': 'https://music.163.com/',
          },
        ),
      );
      final data = response.data;
      return data is String ? jsonDecode(data) : data;
    } on DioException catch (error) {
      if (isLrclib && error.response?.statusCode == 429) {
        final seconds =
            int.tryParse(error.response?.headers.value('retry-after') ?? '') ??
            60;
        _lrclibRetryAfter = DateTime.now().add(Duration(seconds: seconds));
      }
      return null;
    } on FormatException {
      return null;
    }
  }
}
