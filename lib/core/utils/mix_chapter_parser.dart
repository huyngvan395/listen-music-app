class MixChapter {
  final Duration startTime;
  final String title;

  const MixChapter(this.startTime, this.title);
}

class MixChapterParser {
  static const _timestamp = r'(\d{1,6}(?::\d{2}){1,2})';
  static final _leadingTime = RegExp(
    '^(?:\\[$_timestamp\\]|$_timestamp(?=\\s|[-–—:]))'
    '\\s*[-–—:]?\\s*(.+)\$',
  );
  static final _trailingTime = RegExp(
    '^(.+?)(?:\\s*[-–—]\\s*|\\s+)(?:\\[$_timestamp\\]|$_timestamp)\$',
  );
  static final _listPrefix = RegExp(r'^(?:[•*+-]\s+|\d+[.)]\s+)');
  static final _link = RegExp(r'(?:https?://|www\.)\S+', caseSensitive: false);
  static final _titleContent = RegExp(r'[\p{L}\p{N}]', unicode: true);

  static List<MixChapter> parse(
    String? description, {
    required Duration duration,
  }) {
    if (description == null || duration <= Duration.zero) return const [];
    final chapters = <Duration, MixChapter>{};
    for (final line in description.split(RegExp(r'[\r\n]+'))) {
      final cleaned = line.trim().replaceFirst(_listPrefix, '');
      final leading = _leadingTime.firstMatch(cleaned);
      final trailing = leading == null
          ? _trailingTime.firstMatch(cleaned)
          : null;
      final timestamp =
          leading?[1] ?? leading?[2] ?? trailing?[2] ?? trailing?[3];
      final label = leading?[3] ?? trailing?[1];
      if (timestamp == null || label == null) continue;
      final start = _parseTime(timestamp);
      final title = label.replaceAll(_link, '').trim();
      if (start == null ||
          start >= duration ||
          !_titleContent.hasMatch(title)) {
        continue;
      }
      chapters.putIfAbsent(start, () => MixChapter(start, title));
    }
    return chapters.values.toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
  }

  static Duration? _parseTime(String timestamp) {
    final parts = timestamp.split(':').map(int.tryParse).toList();
    final seconds = parts.last;
    final minutes = parts[parts.length - 2];
    final hours = parts.length == 3 ? parts.first : 0;
    if (seconds == null ||
        seconds >= 60 ||
        minutes == null ||
        hours == null ||
        (parts.length == 3 && minutes >= 60)) {
      return null;
    }
    return Duration(hours: hours, minutes: minutes, seconds: seconds);
  }
}

MixChapter? currentChapterAt(List<MixChapter> chapters, Duration position) {
  for (final chapter in chapters.reversed) {
    if (chapter.startTime <= position) return chapter;
  }
  return null;
}
