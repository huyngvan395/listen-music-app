import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/lyric_line.dart';
import '../utils/lrc_parser.dart';
import '../utils/track_metadata_cleaner.dart';
import '../utils/vietnamese_normalizer.dart';
import '../utils/waveform_aligner.dart';
import 'lyrics_aligner.dart';

typedef LyricsRequest = ({
  String title,
  String artist,
  Duration? duration,
  String? waveformUrl,
});

/// Mức tin cậy của mốc thời gian so với bản đang phát.
enum LyricsTiming {
  /// Bản lời có thời lượng khớp với bản đang phát.
  matched,

  /// Mốc thời gian đã được tự dịch/co giãn theo waveform của bản đang phát.
  aligned,

  /// Chưa có bằng chứng lời khớp nhịp, không nên tự chạy theo nhạc.
  unverified,
}

class LyricsCandidate {
  final String trackName;
  final String artistName;
  final Duration? duration;
  final String source;
  final List<LyricLine> synced;
  final String? plain;
  final double score;
  final LyricsTiming timing;

  const LyricsCandidate({
    required this.trackName,
    required this.artistName,
    this.duration,
    required this.source,
    this.synced = const [],
    this.plain,
    this.score = 0,
    this.timing = LyricsTiming.matched,
  });

  bool get isSynced => synced.isNotEmpty;

  LyricsCandidate _withTiming(LyricsTiming timing, [List<LyricLine>? lines]) =>
      LyricsCandidate(
        trackName: trackName,
        artistName: artistName,
        duration: duration,
        source: source,
        synced: lines ?? synced,
        plain: plain,
        score: score,
        timing: timing,
      );
}

class SongLyrics {
  final List<LyricLine> synced;
  final String? plain;
  final String source;
  final Duration? duration;
  final String? matchedTitle;
  final String? matchedArtist;
  final LyricsTiming timing;
  final List<LyricsCandidate> candidates;

  const SongLyrics({
    this.synced = const [],
    this.plain,
    this.source = 'LRCLIB',
    this.duration,
    this.matchedTitle,
    this.matchedArtist,
    this.timing = LyricsTiming.matched,
    this.candidates = const [],
  });

  SongLyrics selectCandidate(LyricsCandidate candidate) {
    return SongLyrics(
      synced: candidate.synced,
      plain: candidate.plain,
      source: candidate.source,
      duration: candidate.duration,
      matchedTitle: candidate.trackName,
      matchedArtist: candidate.artistName,
      timing: candidate.timing,
      candidates: candidates,
    );
  }
}

class LyricsService {
  static const _webApiBase = String.fromEnvironment('WEB_API_BASE_URL');
  static const _lrclib = 'lrclib.net';
  static const _netease = 'music.163.com';
  static const double minTitleScore = 0.78;
  static const int maxDurationDeltaSeconds = 25;

  /// Trong khoảng này thì coi như cùng một bản thu, không cần đối chiếu waveform.
  static const _sameRecording = Duration(milliseconds: 600);

  /// Không đối chiếu được nhưng thời lượng đủ gần để vẫn chạy theo nhạc.
  static const _closeEnough = Duration(seconds: 3);

  final Dio _dio;
  final LyricsAligner? _aligner;
  final _cache = <LyricsRequest, Future<SongLyrics?>>{};
  DateTime? _lrclibRetryAfter;

  LyricsService(this._dio, {LyricsAligner? aligner}) : _aligner = aligner;

  Future<SongLyrics?> load(LyricsRequest request) =>
      _cache.putIfAbsent(request, () => _load(request));

  void evict(LyricsRequest request) => _cache.remove(request);

  Future<SongLyrics?> _load(LyricsRequest request) async {
    final meta = TrackMetadataCleaner.parseTrackMeta(
      request.title,
      request.artist,
    );
    if (meta.title.isEmpty) return null;

    final duration = request.duration?.inSeconds ?? 0;
    final seconds = duration > 0 && duration <= 3600 ? duration : null;
    // Bản lệch thời lượng vẫn có thể dùng được nếu sau đó đối chiếu được waveform.
    final allowDurationMismatch =
        _aligner != null || TrackMetadataCleaner.isSpeedOrRemix(request.title);
    final requireVietnameseLyrics = TrackMetadataCleaner.hasVietnameseDiacritics(
      meta.title,
    );
    final expectLatinScript = !TrackMetadataCleaner.hasCjkOrHangul(
      request.title,
    );

    final validCandidates = <LyricsCandidate>[];

    // 1. LRCLIB /api/get (chỉ trả sớm nếu đúng bản thu, để không bỏ lỡ bản khớp hơn)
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
        expectLatinScript: expectLatinScript,
        fallbackTitle: credit.title,
        fallbackArtist: credit.artist,
      );
      if (candidate != null) {
        _addCandidate(validCandidates, candidate);
        // Với remix, thời lượng trùng có thể do người đăng lời khai theo tệp của họ,
        // nên cần xem thêm các bản khác.
        if (!TrackMetadataCleaner.isSpeedOrRemix(request.title) &&
            _isWithin(candidate, request, _sameRecording)) {
          return _finish(validCandidates, request);
        }
      }
    }

    // 2. LRCLIB /api/search
    // Không tìm alternate.title đứng một mình để tránh lấy tên ca sĩ làm tên bài hát.
    final queries = <String>{
      if (meta.primary.artist.isNotEmpty)
        '${meta.primary.title} ${meta.primary.artist}',
      meta.primary.title,
      if (meta.alternate != null && meta.alternate!.artist.isNotEmpty)
        '${meta.alternate!.title} ${meta.alternate!.artist}',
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
          expectLatinScript: expectLatinScript,
        );
        if (candidate != null) {
          _addCandidate(validCandidates, candidate);
        }
      }
      if (validCandidates.any((c) => _isWithin(c, request, _closeEnough))) {
        return _finish(validCandidates, request);
      }
    }

    // 3. NetEase
    final neteaseCandidates = await _fromNetEase(
      queries,
      meta: meta,
      seconds: seconds,
      allowDurationMismatch: allowDurationMismatch,
      requireVietnameseLyrics: requireVietnameseLyrics,
      expectLatinScript: expectLatinScript,
    );
    for (final c in neteaseCandidates) {
      _addCandidate(validCandidates, c);
    }
    if (validCandidates.any((c) => c.isSynced)) {
      return _finish(validCandidates, request);
    }

    // 4. Lyrics.ovh (chỉ dùng cho primary credit, không dùng alternate đảo tên nghệ sĩ)
    if (meta.primary.artist.isNotEmpty) {
      final url = kIsWeb
          ? _proxy({
              'provider': 'ovh',
              'artist': meta.primary.artist,
              'title': meta.primary.title,
            })
          : Uri(
              scheme: 'https',
              host: 'api.lyrics.ovh',
              pathSegments: ['v1', meta.primary.artist, meta.primary.title],
            );
      final response = await _get(url);
      final plain = response is Map ? _text(response['lyrics']) : null;
      if (plain != null &&
          _passesLanguageGuard(
            plain,
            requireVietnameseLyrics: requireVietnameseLyrics,
            expectLatinScript: expectLatinScript,
          )) {
        _addCandidate(
          validCandidates,
          LyricsCandidate(
            trackName: meta.primary.title,
            artistName: meta.primary.artist,
            source: 'Lyrics.ovh',
            plain: plain,
            score: 8.0,
          ),
        );
      }
    }

    return _finish(validCandidates, request);
  }

  bool _isWithin(
    LyricsCandidate candidate,
    LyricsRequest request,
    Duration limit,
  ) {
    if (!candidate.isSynced) return false;
    final delta = _delta(candidate, request);
    return delta == null || delta <= limit;
  }

  Duration? _delta(LyricsCandidate candidate, LyricsRequest request) {
    final expected = request.duration;
    final actual = candidate.duration;
    return expected == null || expected <= Duration.zero || actual == null
        ? null
        : (actual - expected).abs();
  }

  /// Khớp nhịp các bản lời với bản đang phát rồi xếp bản đáng tin nhất lên đầu.
  Future<SongLyrics?> _finish(
    List<LyricsCandidate> found,
    LyricsRequest request,
  ) async {
    final candidates = _correctDurations(found, request);
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final synced = candidates.where((c) => c.isSynced).toList();
    final sameRecording = synced.any(
      (c) => _isWithin(c, request, _sameRecording),
    );
    final match = sameRecording || synced.isEmpty
        ? null
        : await _aligner?.align(
            title: request.title,
            duration: request.duration ?? Duration.zero,
            waveformUrl: request.waveformUrl,
            versions: [
              for (final c in synced)
                if (c.duration case final duration?)
                  (title: c.trackName, artist: c.artistName, duration: duration),
            ],
          );

    final altered = TrackMetadataCleaner.isSpeedOrRemix(request.title);
    final closeEnough = altered ? const Duration(seconds: 1) : _closeEnough;
    final timed = <LyricsCandidate>[];
    for (final candidate in candidates) {
      final duration = candidate.duration;
      if (match != null &&
          candidate.isSynced &&
          duration != null &&
          (duration - match.duration).abs() <= const Duration(seconds: 1)) {
        final lines = _retime(
          candidate.synced,
          match.alignment,
          request.duration!,
        );
        if (lines.isNotEmpty) {
          timed.add(candidate._withTiming(LyricsTiming.aligned, lines));
          continue;
        }
      }
      final delta = _delta(candidate, request);
      if (!altered &&
          delta != null &&
          delta.inSeconds > maxDurationDeltaSeconds) {
        continue;
      }
      timed.add(
        !candidate.isSynced ||
                candidate.timing != LyricsTiming.unverified &&
                    (delta == null || delta <= closeEnough)
            ? candidate
            : candidate._withTiming(LyricsTiming.unverified),
      );
    }

    int rank(LyricsCandidate c) => switch (c.timing) {
      _ when !c.isSynced => 2,
      LyricsTiming.aligned => 0,
      LyricsTiming.matched => 1,
      LyricsTiming.unverified => 2,
    };
    timed.sort((a, b) {
      final byTiming = rank(a).compareTo(rank(b));
      return byTiming != 0 ? byTiming : b.score.compareTo(a.score);
    });
    return _buildResult(timed);
  }

  /// LRCLIB có nhiều bản ghi cùng một bộ mốc thời gian nhưng khai thời lượng khác
  /// nhau, thậm chí ngắn hơn câu hát cuối. Lấy thời lượng được khai nhiều nhất cho
  /// cả nhóm và bỏ các bản trùng.
  static List<LyricsCandidate> _correctDurations(
    List<LyricsCandidate> candidates,
    LyricsRequest request,
  ) {
    bool sameTimeline(LyricsCandidate a, LyricsCandidate b) {
      const tolerance = Duration(milliseconds: 500);
      return (a.synced.first.timestamp - b.synced.first.timestamp).abs() <=
              tolerance &&
          (a.synced.last.timestamp - b.synced.last.timestamp).abs() <=
              tolerance;
    }

    final target = TrackMetadataCleaner.isSpeedOrRemix(request.title)
        ? Duration.zero
        : request.duration ?? Duration.zero;
    final synced = candidates.where((c) => c.isSynced).toList();
    final seen = <(String, int, Duration?)>{};
    final out = <LyricsCandidate>[];
    for (final candidate in candidates) {
      if (!candidate.isSynced || candidate.duration == null) {
        out.add(candidate);
        continue;
      }
      final durations = synced
          .where((other) => sameTimeline(candidate, other))
          .where((other) {
            final duration = other.duration;
            return duration != null && duration >= other.synced.last.timestamp;
          })
          .map((other) => other.duration!)
          .toList();
      int votes(Duration duration) => durations
          .where((d) => (d - duration).abs() <= const Duration(seconds: 1))
          .length;
      durations.sort((a, b) {
        final byVotes = votes(b).compareTo(votes(a));
        return byVotes != 0
            ? byVotes
            : (a - target).abs().compareTo((b - target).abs());
      });
      final duration = durations.firstOrNull;
      if (!seen.add((candidate.source, candidate.synced.length, duration))) {
        continue;
      }
      out.add(
        LyricsCandidate(
          trackName: candidate.trackName,
          artistName: candidate.artistName,
          duration: duration,
          source: candidate.source,
          synced: candidate.synced,
          plain: candidate.plain,
          score: candidate.score,
          timing: duration == null
              ? LyricsTiming.unverified
              : candidate.timing,
        ),
      );
    }
    return out;
  }

  /// Chuyển mốc lời sang thời gian của bản đang phát và bỏ các câu nằm ngoài bài.
  static List<LyricLine> _retime(
    List<LyricLine> lines,
    WaveformAlignment alignment,
    Duration duration,
  ) {
    final out = <LyricLine>[];
    for (final line in lines) {
      final time = alignment.toPlaying(line.timestamp);
      if (time >= duration) break;
      if (time < Duration.zero) {
        // Bản đang phát cắt mất đoạn đầu: chỉ giữ câu đang hát dở lúc bắt đầu.
        out.clear();
      }
      out.add(
        LyricLine(
          timestamp: time < Duration.zero ? Duration.zero : time,
          text: line.text,
        ),
      );
    }
    return out;
  }

  bool _passesLanguageGuard(
    String lyricsBody, {
    required bool requireVietnameseLyrics,
    required bool expectLatinScript,
  }) {
    if (requireVietnameseLyrics &&
        !TrackMetadataCleaner.hasVietnameseDiacritics(lyricsBody)) {
      return false;
    }
    if (expectLatinScript &&
        TrackMetadataCleaner.cjkOrHangulRatio(lyricsBody) > 0.25) {
      return false;
    }
    return true;
  }

  LyricsCandidate? _evaluateLrclibRecord(
    Map record, {
    required CleanedTrackMeta meta,
    required int? seconds,
    required bool allowDurationMismatch,
    required bool requireVietnameseLyrics,
    required bool expectLatinScript,
    String? fallbackTitle,
    String? fallbackArtist,
  }) {
    if (record['instrumental'] == true) return null;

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
    if (!_passesLanguageGuard(
      lyricsBody,
      requireVietnameseLyrics: requireVietnameseLyrics,
      expectLatinScript: expectLatinScript,
    )) {
      return null;
    }

    final durNum = record['duration'];
    return LyricsCandidate(
      trackName: trackName,
      artistName: artistName,
      duration: durNum is num
          ? Duration(milliseconds: (durNum * 1000).round())
          : null,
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
    required bool expectLatinScript,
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
            dur: durationMs is num
                ? Duration(milliseconds: durationMs.round())
                : null,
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
        if (!_passesLanguageGuard(
          body,
          requireVietnameseLyrics: requireVietnameseLyrics,
          expectLatinScript: expectLatinScript,
        )) {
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

  /// Quy tắc chấm điểm & loại bỏ cứng chống sai lời, áp dụng cho mọi nguồn:
  /// 1. So khớp tiêu đề ĐỐI XỨNG (không dùng substring/contains dễ dính sai bài).
  /// 2. Kiểm tra xung đột dấu tiếng Việt (VD: "Mơ" != "Mờ", "Đau" != "Đâu").
  /// 3. Bắt buộc khớp nghệ sĩ khi dùng `alternate` (tránh nhầm tên ca sĩ thành tên bài)
  ///    hoặc khi bài có tên ngắn/dễ trùng (1-2 từ như "Stay", "Yêu", "Mơ") và biết ca sĩ.
  /// 4. Loại bỏ chênh lệch thời lượng quá ngưỡng và ưu tiên mạnh bản lệch <= 3s.
  static double? scoreCandidate({
    required CleanedTrackMeta meta,
    required String candidateTitle,
    required String candidateArtist,
    double? candidateDurationSeconds,
    int? trackDurationSeconds,
    bool allowDurationMismatch = false,
  }) {
    final cleanedCandidateTitle = TrackMetadataCleaner.cleanText(
      candidateTitle,
    );
    final rawTarget = cleanedCandidateTitle.isEmpty
        ? candidateTitle
        : cleanedCandidateTitle;
    final targetTitle = VietnameseNormalizer.normalize(rawTarget);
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
    for (var i = 0; i < meta.credits.length; i++) {
      final credit = meta.credits[i];
      final isAlternate = i > 0;
      final cleanedExpected = TrackMetadataCleaner.cleanText(credit.title);
      final rawExpected = cleanedExpected.isEmpty
          ? credit.title
          : cleanedExpected;
      final expected = VietnameseNormalizer.normalize(rawExpected);
      if (expected.isEmpty) continue;

      final titleScore = _symmetricTitleSimilarity(expected, targetTitle);
      if (titleScore < minTitleScore) continue;

      // Nếu cả hai tiêu đề đều có dấu tiếng Việt thì không cho phép xung đột dấu
      if (TrackMetadataCleaner.hasVietnameseDiacritics(rawExpected) &&
          TrackMetadataCleaner.hasVietnameseDiacritics(rawTarget)) {
        final diacriticSim = _symmetricTitleSimilarity(
          _normalizeKeepDiacritics(rawExpected),
          _normalizeKeepDiacritics(rawTarget),
        );
        if (diacriticSim < 0.80) continue;
      }

      final artistScore = _artistSimilarity(credit.artist, candidateArtist);

      // Khi thử credit đảo chiều (alternate), BẮT BUỘC nghệ sĩ phải khớp thật sự
      // để tránh nhận nhầm tên ca sĩ ("Jack", "Sơn Tùng") làm tên bài hát.
      if (isAlternate && artistScore < 0.65) continue;

      final expectedWords = expected.split(' ').where((w) => w.isNotEmpty).length;
      final reliableArtist =
          (meta.artistFromTitle ||
              !TrackMetadataCleaner.isLikelyReupUploader(credit.artist)) &&
          credit.artist.trim().isNotEmpty;

      // Với bài có tên ngắn (1-2 từ như "Stay", "Yêu", "Mơ", "Hồng Nhan") và biết ca sĩ:
      // bắt buộc khớp ca sĩ để tránh lấy bài cùng tên của ca sĩ khác!
      if (reliableArtist && expectedWords <= 2 && artistScore < 0.55) {
        continue;
      }

      // Với bài dài hơn mà biết rõ ca sĩ trong tiêu đề nhưng ca sĩ hoàn toàn khác
      // và thời lượng cũng không sát -> loại bỏ.
      if (meta.artistFromTitle &&
          reliableArtist &&
          artistScore < 0.35 &&
          (delta == null || delta > 8)) {
        continue;
      }

      final exact = expected == targetTitle;
      final durationBonus = switch (delta) {
        null => 0.0,
        <= 3.0 => 8.0,
        <= 8.0 => 4.5,
        _ => 3 / (1 + delta / 12),
      };
      final score =
          (exact ? 12.0 : titleScore * 8.0) +
          artistScore * 6.0 +
          durationBonus;
      if (best == null || score > best) best = score;
    }
    return best;
  }

  /// So khớp tiêu đề đối xứng: kết hợp Token F1 và độ tương đồng ký tự Levenshtein
  /// để các tiêu đề thừa từ (VD: "Đường Về" vs "Đường Về Nhà") bị phạt nặng.
  static double _symmetricTitleSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    if (a == b) return 1.0;

    final tokensA = a.split(' ').where((w) => w.isNotEmpty).toList();
    final tokensB = b.split(' ').where((w) => w.isNotEmpty).toList();
    if (tokensA.isEmpty || tokensB.isEmpty) return 0.0;

    var matched = 0;
    final usedB = <int>{};
    for (final ta in tokensA) {
      for (var j = 0; j < tokensB.length; j++) {
        if (usedB.contains(j)) continue;
        final tb = tokensB[j];
        if (ta == tb ||
            (ta.length >= 4 &&
                tb.length >= 4 &&
                _levenshtein(ta, tb) <= 1)) {
          usedB.add(j);
          matched++;
          break;
        }
      }
    }
    if (matched == 0) return 0.0;

    final tokenF1 = (2.0 * matched) / (tokensA.length + tokensB.length);
    final maxLen = max(a.length, b.length);
    final charSim = 1.0 - (_levenshtein(a, b) / maxLen);
    return min(tokenF1, charSim) * 0.65 + max(tokenF1, charSim) * 0.35;
  }

  /// So khớp nghệ sĩ hỗ trợ nhiều nghệ sĩ/nghệ danh (VD: "JACK - J97" khớp "J97",
  /// "Hà Nhi x Khắc Việt" khớp "Hà Nhi").
  static double _artistSimilarity(String expectedArtist, String candidateArtist) {
    final normExp = VietnameseNormalizer.normalize(expectedArtist);
    final normCand = VietnameseNormalizer.normalize(candidateArtist);
    if (normExp.isEmpty || normCand.isEmpty) return 0.0;
    if (normExp == normCand) return 1.0;

    final splitPattern = RegExp(r'\s*(?:,|&|/|x|-|\bft\.?\b|\bfeat\.?\b)\s*', caseSensitive: false);
    final expParts = expectedArtist
        .split(splitPattern)
        .map(VietnameseNormalizer.normalize)
        .where((s) => s.length >= 2)
        .toList();
    final candParts = candidateArtist
        .split(splitPattern)
        .map(VietnameseNormalizer.normalize)
        .where((s) => s.length >= 2)
        .toList();

    var best = _symmetricTitleSimilarity(normExp, normCand);
    for (final ep in expParts) {
      for (final cp in candParts) {
        if (ep == cp) return 1.0;
        final sim = _symmetricTitleSimilarity(ep, cp);
        if (sim > best) best = sim;
      }
    }
    return best;
  }

  static String _normalizeKeepDiacritics(String input) => input
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static int _levenshtein(String a, String b) {
    final m = a.length;
    final n = b.length;
    if (m == 0) return n;
    if (n == 0) return m;

    var prev = List<int>.generate(n + 1, (j) => j);
    var curr = List<int>.filled(n + 1, 0);
    for (var i = 1; i <= m; i++) {
      curr[0] = i;
      for (var j = 1; j <= n; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = min(min(del, ins), sub);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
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
    final top5 = candidates.take(5).toList();
    final primary = top5.first;
    return SongLyrics(
      synced: primary.synced,
      plain: primary.plain,
      source: primary.source,
      duration: primary.duration,
      matchedTitle: primary.trackName,
      matchedArtist: primary.artistName,
      timing: primary.timing,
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
          // LRCLIB thường chậm nhưng là nguồn có nhiều bản thời lượng nhất.
          receiveTimeout: Duration(seconds: isLrclib ? 8 : 4),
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
