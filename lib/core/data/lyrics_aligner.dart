import 'dart:convert';

import 'package:dio/dio.dart';

import '../utils/track_metadata_cleaner.dart';
import '../utils/vietnamese_normalizer.dart';
import '../utils/waveform_aligner.dart';
import 'soundcloud_service.dart';

/// Một bản lời đồng bộ: tên bài và thời lượng của bản thu mà lời được canh theo.
typedef TimedVersion = ({String title, String artist, Duration duration});

/// Tự khớp nhịp lời với bản đang phát.
///
/// Mốc thời gian trong LRC chỉ đúng với bản thu gốc của nó. Lớp này tìm trên
/// SoundCloud một bản thu có cùng thời lượng với bản lời, rồi so waveform của nó
/// với bản đang phát để biết phải dịch và co giãn mốc lời bao nhiêu.
class LyricsAligner {
  static const _maxReferences = 5;
  static const _maxSpeedReferences = 3;
  static const _durationTolerance = Duration(milliseconds: 1200);

  final Dio _dio;
  final Future<List<Recording>> Function(String query) _search;

  LyricsAligner(this._dio, this._search);

  /// Trả về phép đổi thời gian và thời lượng của bản lời mà nó áp dụng,
  /// hoặc `null` nếu không có bằng chứng đủ chắc chắn.
  Future<({WaveformAlignment alignment, Duration duration})?> align({
    required String title,
    required Duration duration,
    required String? waveformUrl,
    required List<TimedVersion> versions,
  }) async {
    if (versions.isEmpty || duration <= Duration.zero) return null;
    try {
      final best = versions.first;
      final recordings = await _search('${best.title} ${best.artist}'.trim());
      final playingUrl =
          waveformUrl ??
          recordings
              .where(
                (track) =>
                    track.title == title &&
                    (track.duration - duration).abs() <
                        const Duration(seconds: 1),
              )
              .firstOrNull
              ?.waveformUrl;
      if (playingUrl == null) return null;

      final references = _references(
        recordings,
        versions,
        playingUrl: playingUrl,
        duration: duration,
      );
      if (references.isEmpty) return null;

      final waves = await Future.wait([
        _waveform(playingUrl, duration),
        for (final reference in references)
          _waveform(reference.track.waveformUrl, reference.track.duration),
      ]);
      final playing = waves.first;
      if (playing == null) return null;
      final loaded = [
        for (var i = 0; i < references.length; i++)
          if (waves[i + 1] case final wave?)
            (wave: wave, duration: references[i].version.duration),
      ];

      for (final (compare, limit) in [
        (WaveformAligner.align, _maxReferences),
        (WaveformAligner.alignSpeed, _maxSpeedReferences),
      ]) {
        ({WaveformAlignment alignment, Duration duration})? found;
        for (final reference in loaded.take(limit)) {
          final alignment = await compare(reference.wave, playing);
          if (alignment != null &&
              alignment.score > (found?.alignment.score ?? 0)) {
            found = (alignment: alignment, duration: reference.duration);
          }
        }
        if (found != null) return found;
      }
    } on DioException {
      // Thiếu dữ liệu đối chiếu thì coi như chưa xác định được nhịp.
    } on FormatException {
      // SoundCloud trả dữ liệu không đúng định dạng.
    }
    return null;
  }

  List<({Recording track, TimedVersion version})> _references(
    List<Recording> recordings,
    List<TimedVersion> versions, {
    required String playingUrl,
    required Duration duration,
  }) {
    final seen = <String>{playingUrl};
    final out = <({Recording track, TimedVersion version, int rank})>[];
    for (final track in recordings) {
      if (!seen.add(track.waveformUrl)) continue;
      final trackTitle = ' ${VietnameseNormalizer.normalize(track.title)} ';
      final tags = TrackMetadataCleaner.versionTags(track.title);
      for (final (rank, version) in versions.indexed) {
        final gap = (track.duration - version.duration).abs();
        final name = VietnameseNormalizer.normalize(
          TrackMetadataCleaner.cleanText(version.title),
        );
        final versionTags = TrackMetadataCleaner.versionTags(version.title);
        if (gap > _durationTolerance ||
            // Bản đối chiếu phải gần bản lời hơn chính bản đang phát.
            gap + const Duration(milliseconds: 300) >
                (duration - version.duration).abs() ||
            name.isEmpty ||
            !trackTitle.contains(' $name ') ||
            // Bản cover/remix trùng thời lượng ngẫu nhiên có nhịp khác bản lời.
            tags.length != versionTags.length ||
            !tags.containsAll(versionTags)) {
          continue;
        }
        out.add((track: track, version: version, rank: rank));
        break;
      }
    }
    out.sort((a, b) => a.rank.compareTo(b.rank));
    return [
      for (final item in out.take(_maxReferences))
        (track: item.track, version: item.version),
    ];
  }

  Future<Waveform?> _waveform(String url, Duration duration) async {
    try {
      final response = await _dio.get<Object?>(
        url,
        options: Options(receiveTimeout: const Duration(seconds: 6)),
      );
      final data = response.data;
      final body = data is String ? jsonDecode(data) : data;
      final samples = body is Map ? body['samples'] : null;
      if (samples is! List || samples.length < 100) return null;
      return (
        samples: [for (final value in samples.whereType<num>()) value.toDouble()],
        duration: duration,
      );
    } on DioException {
      return null;
    } on FormatException {
      return null;
    }
  }
}
