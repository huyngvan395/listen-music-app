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

class LyricsCandidate {
  final String trackName;
  final String artistName;
  final Duration? duration;
  final String source;
  final List<LyricLine> synced;
  final String? plain;
  final double score;

  const LyricsCandidate({
    required this.trackName,
    required this.artistName,
    this.duration,
    required this.source,
    this.synced = const [],
    this.plain,
    this.score = 0,
  });

  bool get isSynced => synced.isNotEmpty;
}

class SongLyrics {
  final List<LyricLine> synced;
  final String? plain;
  final String source;
  final Duration? duration;
  final List<LyricsCandidate> candidates;

  const SongLyrics({
    this.synced = const [],
    this.plain,
    this.source = 'LRCLIB',
    this.duration,
    this.candidates = const [],
  });

  SongLyrics selectCandidate(LyricsCandidate candidate) {
    return SongLyrics(
      synced: candidate.synced,
      plain: candidate.plain,
      source: candidate.source,
      duration: candidate.duration,
      candidates: candidates,
    );
  }
}

class LyricsService {
  static const _webApiBase = String.fromEnvironment('WEB_API_BASE_URL');
  static const _lrclib = 'lrclib.net';
  static const _netease = 'music.163.com';
  static const double minTitleScore = 0.72;
  static const int maxDurationDeltaSeconds = 35;

  final Dio _dio;
  final _cache = <LyricsRequest, Future<SongLyrics?>>{};
  DateTime? _lrclibRetryAfter;

  LyricsService(this._dio);

  Future<SongLyrics?> load(LyricsRequest request) =>
      _cache.putIfAbsent(request, () => _load(request));

  void evict(LyricsRequest request) => _cache.remove(request);

  Future<SongLyrics?> _load(LyricsRequest request) async {
    final embedded = LrcParser.parse(request.embeddedLrc);
    if (embedded.isNotEmpty) {
      final candidate = LyricsCandidate(
        trackName: request.title,
        artistName: request.artist,
        duration: request.duration,
        source: 'Embedded',
        synced: embedded,
        score: 100,
      );
      return SongLyrics(
        synced: embedded,
        source: 'Embedded',
        duration: request.duration,
        candidates: [candidate],
      );
    }

    final meta = TrackMetadataCleaner.parseTrackMeta(
      request.title,
      request.artist,
    );
    if (meta.title.isEmpty) return null;

    final duration = request.duration?.inSeconds ?? 0;
    final seconds = duration > 0 && duration <= 3600 ? duration : null;
    final allowDurationMismatch = TrackMetadataCleaner.isSpeedOrRemix(
      request.title,
    );
    final requireVietnameseLyrics = TrackMetadataCleaner.hasVietnameseDiacritics(
      meta.title,
    );

    final validCandidates = <LyricsCandidate>[];

    // 1. LRCLIB /api/get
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
      final candidate = _evaluateLrclibRecord(
        response,
        meta: meta,
        seconds: seconds,
        allowDurationMismatch: allowDurationMismatch,
        requireVietnameseLyrics: requireVietnameseLyrics,
        fallbackTitle: credit.title,
        fallbackArtist: credit.artist,
      );
      if (candidate != null) {
        _addCandidate(validCandidates, candidate);
        if (candidate.isSynced && candidate.score >= 18) {
          return _buildResult(validCandidates);
        }
      }
    }

    // 2. LRCLIB /api/search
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
      for (final record in response.whereType<Map>()) {
        final candidate = _evaluateLrclibRecord(
          record,
          meta: meta,
          seconds: seconds,
          allowDurationMismatch: allowDurationMismatch,
          requireVietnameseLyrics: requireVietnameseLyrics,
        );
        if (candidate != null) {
          _addCandidate(validCandidates, candidate);
        }
      }
      if (validCandidates.any((c) => c.isSynced)) {
        return _buildResult(validCandidates);
      }
    }

    // 3. NetEase
    final neteaseCandidates = await _fromNetEase(
      queries,
      meta: meta,
      seconds: seconds,
      allowDurationMismatch: allowDurationMismatch,
      requireVietnameseLyrics: requireVietnameseLyrics,
    );
    for (final c in neteaseCandidates) {
      _addCandidate(validCandidates, c);
    }
    if (validCandidates.any((c) => c.isSynced)) {
      return _buildResult(validCandidates);
    }

    // 4. Lyrics.ovh (plain text)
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
      if (plain == null) continue;
      if (requireVietnameseLyrics &&
          !TrackMetadataCleaner.hasVietnameseDiacritics(plain)) {
        continue;
      }
      _addCandidate(
        validCandidates,
        LyricsCandidate(
          trackName: credit.title,
          artistName: credit.artist,
          source: 'Lyrics.ovh',
          plain: plain,
          score: 8.0,
        ),
      );
      break;
    }

    return _buildResult(validCandidates);
  }

  LyricsCandidate? _evaluateLrclibRecord(
    Map record, {
    required CleanedTrackMeta meta,
    required int? seconds,
    required bool allowDurationMismatch,
    required bool requireVietnameseLyrics,
    String? fallbackTitle,
    String? fallbackArtist,
  }) {
    final trackName =
        _text(record['trackName'] ?? record['name']) ?? fallbackTitle ?? '';
    final artistName = _text(record['artistName']) ?? fallbackArtist ?? '';
    final score = scoreCandidate(
      meta: meta,
      candidateTitle: trackName,
      candidateArtist: artistName,
      candidateDurationSeconds: record['duration'] is num
          ? (record['duration'] as num).toDouble()
          : null,
      trackDurationSeconds: seconds,
      allowDurationMismatch: allowDurationMismatch,
    );
    if (score == null) return null;

    final synced = LrcParser.parse(_text(record['syncedLyrics']));
    final plain = _text(record['plainLyrics']);
    if (synced.isEmpty && plain == null) return null;

    final lyricsBody = synced.isNotEmpty
        ? synced.map((l) => l.text).join('\n')
        : (plain ?? '');
    if (requireVietnameseLyrics &&
        !TrackMetadataCleaner.hasVietnameseDiacritics(lyricsBody)) {
      return null;
    }

    final durNum = record['duration'];
    return LyricsCandidate(
      trackName: trackName,
      artistName: artistName,
      duration: durNum is num ? Duration(seconds: durNum.round()) : null,
      source: 'LRCLIB',
      synced: synced,
      plain: plain,
      score: score + (synced.isNotEmpty ? 20 : 0),
    );
  }

  Future<List<LyricsCandidate>> _fromNetEase(
    Set<String> queries, {
    required CleanedTrackMeta meta,
    required int? seconds,
    required bool allowDurationMismatch,
    required bool requireVietnameseLyrics,
  }) async {
    final requested = <String>{};
    final out = <LyricsCandidate>[];

    for (final query in queries) {
      final songs = await _searchNetEase(query);
      final ranked =
          <({String id, String name, String artist, Duration? dur, double score})>[];
      for (final song in songs.whereType<Map>()) {
        final id = song['id'];
        if (id is! int || id <= 0 || requested.contains('$id')) continue;
        final artists = song['artists'];
        final artist = artists is List
            ? artists
                  .whereType<Map>()
                  .map((a) => _text(a['name']))
                  .nonNulls
                  .join(' & ')
            : '';
        final durationMs = song['duration'];
        final durSec = durationMs is num ? durationMs / 1000.0 : null;
        final name = _text(song['name']) ?? '';
        final score = scoreCandidate(
          meta: meta,
          candidateTitle: name,
          candidateArtist: artist,
          candidateDurationSeconds: durSec,
          trackDurationSeconds: seconds,
          allowDurationMismatch: allowDurationMismatch,
        );
        if (score != null) {
          ranked.add((
            id: '$id',
            name: name,
            artist: artist,
            dur: durSec != null ? Duration(seconds: durSec.round()) : null,
            score: score,
          ));
        }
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
        if (synced.isEmpty) continue;
        final body = synced.map((l) => l.text).join('\n');
        if (requireVietnameseLyrics &&
            !TrackMetadataCleaner.hasVietnameseDiacritics(body)) {
          continue;
        }
        out.add(
          LyricsCandidate(
            trackName: item.name,
            artistName: item.artist,
            duration: item.dur,
            source: 'NetEase',
            synced: synced,
            score: item.score + 20,
          ),
        );
      }
      if (out.any((c) => c.isSynced)) break;
    }
    return out;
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

  /// Quy tắc chấm điểm & loại bỏ cứng áp dụng cho tất cả nguồn lời bài hát.
  static double? scoreCandidate({
    required CleanedTrackMeta meta,
    required String candidateTitle,
    required String candidateArtist,
    double? candidateDurationSeconds,
    int? trackDurationSeconds,
    bool allowDurationMismatch = false,
  }) {
    final targetTitle = _normalizeTitle(candidateTitle);
    if (targetTitle.isEmpty) return null;

    final delta =
        candidateDurationSeconds != null && trackDurationSeconds != null
        ? (candidateDurationSeconds - trackDurationSeconds).abs()
        : null;

    if (!allowDurationMismatch &&
        delta != null &&
        delta > maxDurationDeltaSeconds) {
      return null;
    }

    double? best;
    for (final credit in meta.credits) {
      final expected = _normalizeTitle(credit.title);
      if (expected.isEmpty) continue;

      final titleScore = VietnameseNormalizer.matchScore(expected, targetTitle);
      if (titleScore < minTitleScore) {
        continue;
      }

      final artistScore = VietnameseNormalizer.matchScore(
        credit.artist,
        candidateArtist,
      );
      final exact = expected == targetTitle;
      if (!exact &&
          ((expected.length - targetTitle.length).abs() >
                  expected.length * 0.25 &&
              artistScore < 0.5 ||
              (expected.length - targetTitle.length).abs() >
                      expected.length * 0.35 &&
                  titleScore < 0.85)) {
        continue;
      }

      final durationBonus = switch (delta) {
        null => 0.0,
        <= 3.0 => 6.0,
        <= 8.0 => 3.5,
        _ => 3 / (1 + delta / 12),
      };
      final score =
          (exact ? 12.0 : titleScore * 8.0) + artistScore * 4 + durationBonus;
      if (best == null || score > best) best = score;
    }
    return best;
  }

  void _addCandidate(List<LyricsCandidate> list, LyricsCandidate candidate) {
    final key =
        '${_normalizeTitle(candidate.trackName)}__${candidate.source}__${candidate.duration?.inSeconds ?? 0}';
    final exists = list.any(
      (c) =>
          '${_normalizeTitle(c.trackName)}__${c.source}__${c.duration?.inSeconds ?? 0}' ==
          key,
    );
    if (!exists) {
      list.add(candidate);
    }
  }

  SongLyrics? _buildResult(List<LyricsCandidate> candidates) {
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final top5 = candidates.take(5).toList();
    final primary = top5.first;
    return SongLyrics(
      synced: primary.synced,
      plain: primary.plain,
      source: primary.source,
      duration: primary.duration,
      candidates: top5,
    );
  }

  static String _normalizeTitle(String input) {
    final cleaned = TrackMetadataCleaner.cleanText(input);
    return VietnameseNormalizer.normalize(cleaned.isEmpty ? input : cleaned);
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
