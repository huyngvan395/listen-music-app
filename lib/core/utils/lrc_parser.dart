import '../models/lyric_line.dart';

/// Bộ phân tích lời bài hát chuẩn `.lrc` (hỗ trợ nhiều mốc thời gian trên một dòng).
class LrcParser {
  static final RegExp _timeTagRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');

  static List<LyricLine> parse(String? lrcContent) {
    if (lrcContent == null || lrcContent.trim().isEmpty) {
      return const [];
    }

    final lines = <LyricLine>[];
    for (final rawLine in lrcContent.split('\n')) {
      final matches = _timeTagRegex.allMatches(rawLine).toList();
      if (matches.isEmpty) continue;

      final text = rawLine.replaceAll(_timeTagRegex, '').trim();
      if (text.isEmpty) continue;

      for (final match in matches) {
        final minutes = int.tryParse(match.group(1) ?? '0') ?? 0;
        final seconds = int.tryParse(match.group(2) ?? '0') ?? 0;
        final fracStr = match.group(3) ?? '0';
        int milliseconds = 0;
        if (fracStr.length == 1) {
          milliseconds = (int.tryParse(fracStr) ?? 0) * 100;
        } else if (fracStr.length == 2) {
          milliseconds = (int.tryParse(fracStr) ?? 0) * 10;
        } else if (fracStr.length >= 3) {
          milliseconds = int.tryParse(fracStr.substring(0, 3)) ?? 0;
        }

        lines.add(
          LyricLine(
            timestamp: Duration(
              minutes: minutes,
              seconds: seconds,
              milliseconds: milliseconds,
            ),
            text: text,
          ),
        );
      }
    }

    lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return lines;
  }

  /// Tìm chỉ số dòng lời bài hát đang khớp với [position] hiện tại.
  static int activeIndexAt(List<LyricLine> lines, Duration position) {
    if (lines.isEmpty) return -1;
    int active = 0;
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].timestamp <= position) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }
}
