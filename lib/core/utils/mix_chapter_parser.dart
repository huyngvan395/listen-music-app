class MixChapter {
  final Duration startTime;
  final String title;
  final bool isEstimated;

  const MixChapter(this.startTime, this.title, {this.isEstimated = false});
}

class MixChapterParser {
  static const _timestamp = r'(\d{1,6}(?::\d{2}){1,2})';
  static final _leadingTime = RegExp(
    '^(?:\\[$_timestamp\\]|$_timestamp(?=\\s|[-–—:→]))'
    '\\s*(?:->|[-–—:→])?\\s*(.+)\$',
  );
  static final _trailingTime = RegExp(
    '^(.+?)(?:\\s*[-–—]\\s*|\\s+)'
    '(?:\\[$_timestamp\\]|\\($_timestamp\\)|$_timestamp)\$',
  );
  static final _listPrefix = RegExp(r'^(?:[•*+-]\s+|\d+[.)]\s+)');
  static final _link = RegExp(r'(?:https?://|www\.)\S+', caseSensitive: false);
  static final _titleContent = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final _inlineTime = RegExp(
    '(?:^|\\s+)(?:\\[$_timestamp\\]|$_timestamp)(?=\\s|[-–—:→])',
  );
  static final _mashup = RegExp(r'\bmash[\s-]?up\b', caseSensitive: false);
  static final _mashupSeparator = RegExp(
    r'\s+[x×]\s+|\s*[+/|,]\s*',
    caseSensitive: false,
  );
  static final _sectionEdge = RegExp(r'^[\s:–—-]+|[\s:–—-]+$');

  static List<MixChapter> parse(
    String? description, {
    required Duration duration,
  }) {
    if (description == null || duration <= Duration.zero) return const [];
    final chapters = <Duration, MixChapter>{};
    for (final line in _lines(description)) {
      final cleaned = line.trim().replaceFirst(_listPrefix, '');
      final leading = _leadingTime.firstMatch(cleaned);
      final trailing = leading == null
          ? _trailingTime.firstMatch(cleaned)
          : null;
      final timestamp =
          leading?[1] ??
          leading?[2] ??
          trailing?[2] ??
          trailing?[3] ??
          trailing?[4];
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

  static Iterable<String> _lines(String text) sync* {
    for (final rawLine in text.split(RegExp(r'[\r\n;]+'))) {
      final times = _inlineTime.allMatches(rawLine).toList();
      if (times.length < 2) {
        yield rawLine;
        continue;
      }
      for (var i = 0; i < times.length; i++) {
        final end = i + 1 < times.length ? times[i + 1].start : rawLine.length;
        yield rawLine.substring(times[i].start, end).trim();
      }
    }
  }

  static List<MixChapter> fromComments(
    Iterable<String> comments, {
    required Duration duration,
  }) {
    var best = const <MixChapter>[];
    for (final comment in comments) {
      final chapters = parse(comment, duration: duration);
      if (chapters.length >= 2 && chapters.length > best.length) {
        best = chapters;
      }
    }
    return best;
  }

  static List<MixChapter> estimateFromTitle(
    String title, {
    required Duration duration,
  }) {
    if (!_mashup.hasMatch(title) || duration <= Duration.zero) return const [];
    final titles = title
        .replaceAll(
          RegExp(r'[\[(]\s*mash[\s-]?up\s*[\])]', caseSensitive: false),
          '',
        )
        .replaceAll(_mashup, '')
        .split(_mashupSeparator)
        .map((part) => part.replaceAll(_sectionEdge, ''))
        .where((part) => _titleContent.hasMatch(part))
        .toList();
    if (titles.length < 2 || duration.inMilliseconds < titles.length) {
      return const [];
    }
    return [
      for (final (index, title) in titles.indexed)
        MixChapter(
          Duration(
            milliseconds: duration.inMilliseconds * index ~/ titles.length,
          ),
          title,
          isEstimated: true,
        ),
    ];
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
  final index = currentChapterIndexAt(chapters, position);
  return index >= 0 ? chapters[index] : null;
}

int currentChapterIndexAt(List<MixChapter> chapters, Duration position) {
  var low = 0;
  var high = chapters.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (chapters[middle].startTime <= position) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low - 1;
}
