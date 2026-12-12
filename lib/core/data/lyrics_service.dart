import 'package:dio/dio.dart';

import '../models/lyric_line.dart';
import '../utils/lrc_parser.dart';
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
  final String? trackName;
  final String? artistName;

  const SongLyrics({
    required this.synced,
    this.plain,
    this.trackName,
    this.artistName,
  });
}

typedef _Lookup = ({String title, String artist, int? seconds});

class LyricsService {
  static final _annotations = RegExp(r'\([^()]*\)|\[[^\[\]]*\]');
  static final _releaseTag = RegExp(
    r'\b(?:official|mv|audio|video|lyrics?|remix|lo[ -]?fi\s+ver(?:sion)?)\b|\bf(?:ea)?t\.',
    caseSensitive: false,
  );
  static final _feature = RegExp(
    r'\s+f(?:ea)?t\.?\s+.*$',
    caseSensitive: false,
  );
  static final _versionSuffix = RegExp(
    r'\s+(?:(?:[-–—]\s+dj\s+[^-–—]+\s+)?remix|lo[ -]?fi\s+ver(?:sion)?\.?)$',
    caseSensitive: false,
  );
  static final _artistTitleSeparator = RegExp(r'\s+[-–—]\s+');
  static final _separatorSuffix = RegExp(r'\s+[-–—]+\s*$');
  static final _whitespace = RegExp(r'\s+');

  final Dio _dio;
  final _cache = <_Lookup, Future<SongLyrics?>>{};
  DateTime? _retryAfter;

  LyricsService(this._dio);

  static String cleanTitle(String title) {
    return title
        .split('|')
        .first
        .replaceAllMapped(
          _annotations,
          (match) => _releaseTag.hasMatch(match[0]!) ? ' ' : match[0]!,
        )
        .replaceFirst(_feature, '')
        .trim()
        .replaceFirst(_versionSuffix, '')
        .replaceFirst(_separatorSuffix, '')
        .replaceAll(_whitespace, ' ')
        .trim();
  }

  Future<SongLyrics?> load(LyricsRequest request) async {
    if (request.embeddedLrc case final lrc?) {
      final lines = LrcParser.parse(lrc);
      if (lines.isNotEmpty) return SongLyrics(synced: lines);
    }
    final lookup = _lookup(request);
    if (lookup.title.isEmpty) return null;
    final task = _cache.putIfAbsent(lookup, () => _loadRemote(lookup));
    try {
      return await task;
    } catch (_) {
      if (identical(_cache[lookup], task)) _cache.remove(lookup);
      rethrow;
    }
  }

  void evict(LyricsRequest request) => _cache.remove(_lookup(request));

  _Lookup _lookup(LyricsRequest request) {
    final seconds = request.duration?.inSeconds;
    return (
      title: cleanTitle(request.title),
      artist: request.artist.trim().replaceFirst(_feature, '').trim(),
      seconds: seconds != null && seconds > 0 && seconds <= 3600
          ? seconds
          : null,
    );
  }

  Future<SongLyrics?> _loadRemote(_Lookup lookup) async {
    if (lookup.artist.isNotEmpty) {
      try {
        final body = await _get('get', {
          'track_name': lookup.title,
          'artist_name': lookup.artist,
          'duration': ?lookup.seconds,
        });
        if (body is! Map) throw const FormatException('Invalid LRCLIB record');
        return _parse(body);
      } on DioException catch (error) {
        if (error.response?.statusCode != 404) rethrow;
      }
    }

    // Chapter labels may have the artist on either side of the title.
    final keywords = lookup.title.replaceAll(_artistTitleSeparator, ' ');
    final body = await _get('search', {
      'q': '$keywords ${lookup.artist}'.trim(),
    });
    if (body is! List) {
      throw const FormatException('Invalid LRCLIB search response');
    }
    final title = VietnameseNormalizer.normalize(lookup.title);
    final artist = VietnameseNormalizer.normalize(lookup.artist);
    var bestScore = -1.0;
    SongLyrics? best;
    for (final record in body.whereType<Map>()) {
      final name =
          record['trackName'] as String? ?? record['name'] as String? ?? '';
      final recording = VietnameseNormalizer.normalize(name);
      final cleanRecording = VietnameseNormalizer.normalize(cleanTitle(name));
      final performer = VietnameseNormalizer.normalize(
        record['artistName'] as String? ?? '',
      );
      final combined =
          artist.isEmpty &&
          (title == '$performer $recording' ||
              title == '$recording $performer');
      if (!combined && title != cleanRecording && title != recording) continue;
      final sameArtist =
          artist.isNotEmpty &&
          VietnameseNormalizer.matchScore(artist, performer) >= 0.88;
      final seconds = record['duration'];
      final targetSeconds = lookup.seconds;
      final durationDelta = seconds is num && targetSeconds != null
          ? (seconds - targetSeconds).abs()
          : null;
      if (artist.isNotEmpty &&
          !sameArtist &&
          (durationDelta == null || durationDelta > 3)) {
        continue;
      }
      final lyrics = _parse(record);
      if (lyrics == null) continue;
      final score =
          (recording == title || combined ? 8 : 0) +
          (sameArtist ? 4 : 0) +
          (durationDelta == null ? 0.0 : 2 / (1 + durationDelta)) +
          (lyrics.synced.isNotEmpty ? 1 : 0);
      if (score > bestScore) {
        bestScore = score;
        best = lyrics;
      }
    }
    return best;
  }

  Future<dynamic> _get(String endpoint, Map<String, dynamic> query) async {
    if (_retryAfter case final until? when DateTime.now().isBefore(until)) {
      throw StateError('LRCLIB is rate limited');
    }
    try {
      final response = await _dio.get<dynamic>(
        'https://lrclib.net/api/$endpoint',
        queryParameters: query,
        options: Options(
          headers: const {
            'Lrclib-Client':
                'SoundWave/1.0.0 (https://github.com/huyngvan395/listen-music-app)',
          },
        ),
      );
      return response.data;
    } on DioException catch (error) {
      final response = error.response;
      if (response?.statusCode == 429) {
        final seconds =
            int.tryParse(response?.headers.value('retry-after') ?? '') ?? 60;
        _retryAfter = DateTime.now().add(Duration(seconds: seconds));
      }
      rethrow;
    }
  }

  SongLyrics? _parse(Map body) {
    final synced = LrcParser.parse(body['syncedLyrics'] as String?);
    final plain = (body['plainLyrics'] as String?)?.trim() ?? '';
    if (synced.isEmpty && plain.isEmpty) return null;
    return SongLyrics(
      synced: synced,
      plain: plain.isEmpty ? null : plain,
      trackName: body['trackName'] as String? ?? body['name'] as String?,
      artistName: body['artistName'] as String?,
    );
  }
}
