import '../models/lyric_line.dart';

/// Bộ phân tích lời bài hát chuẩn `.lrc`:
/// - Quy đổi chính xác mili-giây cho 1, 2, 3 chữ số thập phân (hỗ trợ cả `.` và `:`).
/// - Hỗ trợ nhiều mốc thời gian trên cùng một dòng.
/// - Đọc thẻ `[offset:+/-ms]` theo chuẩn LRC quốc tế (`+500` = lời chạy sớm 500ms).
/// - Lọc sạch các dòng credit rác và thông báo nhạc không lời của NetEase.
class LrcParser {
  static final RegExp _timeTagRegex = RegExp(
    r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]',
  );
  static final RegExp _offsetTagRegex = RegExp(
    r'\[offset:\s*([+-]?\d+)\s*\]',
    caseSensitive: false,
  );
  /// Thẻ của định dạng LRC mở rộng: `{agent:v1}` (người hát) và `<00:32.51>`
  /// (mốc từng chữ).
  static final RegExp _inlineTagRegex = RegExp(
    r'\{[a-z]+(?::[^{}]*)?\}|<\d{1,2}:\d{2}(?:[.:]\d{1,3})?>',
    caseSensitive: false,
  );
  static final RegExp _creditLineRegex = RegExp(
    r'^(?:作词|作曲|编曲|制作人|和声|混音|母带|录音|出品|发行|演唱|词|曲|'
    r'lyricist|composer|arranger|producer|synced\s+by|lrc\s+by|ti|ar|al|by)\s*[:：]|'
    r'纯音乐[，,\s]*请欣赏',
    caseSensitive: false,
  );

  static List<LyricLine> parse(String? lrcContent) {
    if (lrcContent == null || lrcContent.trim().isEmpty) {
      return const [];
    }

    var offsetMs = 0;
    final offsetMatch = _offsetTagRegex.firstMatch(lrcContent);
    if (offsetMatch != null) {
      offsetMs = int.tryParse(offsetMatch.group(1) ?? '0') ?? 0;
    }

    final lines = <LyricLine>[];
    for (final rawLine in lrcContent.split('\n')) {
      final matches = _timeTagRegex.allMatches(rawLine).toList();
      if (matches.isEmpty) continue;

      final text = rawLine
          .replaceAll(_timeTagRegex, '')
          .replaceAll(_inlineTagRegex, '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (text.isEmpty || _creditLineRegex.hasMatch(text)) continue;

      for (final match in matches) {
        final minutes = int.tryParse(match.group(1) ?? '0') ?? 0;
        final seconds = int.tryParse(match.group(2) ?? '0') ?? 0;
        final fracStr = match.group(3) ?? '';
        final milliseconds = fracStr.isEmpty
            ? 0
            : int.tryParse(fracStr.padRight(3, '0').substring(0, 3)) ?? 0;

        // Theo chuẩn LRC quốc tế: [offset:+500] nghĩa là lời chạy sớm hơn 500ms
        // (tương đương effectivePosition = position + offset, hay timestamp - offset).
        final rawMs =
            Duration(
              minutes: minutes,
              seconds: seconds,
              milliseconds: milliseconds,
            ).inMilliseconds -
            offsetMs;

        lines.add(
          LyricLine(
            timestamp: Duration(milliseconds: rawMs < 0 ? 0 : rawMs),
            text: text,
          ),
        );
      }
    }

    lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return lines;
  }

  /// Trả về chỉ số dòng đang hát tại [position] cộng bù [userOffset].
  /// Nếu chưa tới mốc đầu tiên thì trả về `-1`.
  static int activeIndexAt(
    List<LyricLine> lines,
    Duration position, {
    Duration userOffset = Duration.zero,
  }) {
    if (lines.isEmpty) return -1;
    final effective = position + userOffset;
    if (effective < lines.first.timestamp) return -1;

    int active = -1;
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].timestamp <= effective) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }
}
