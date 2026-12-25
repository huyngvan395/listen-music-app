import '../models/track.dart';
import 'mix_chapter_parser.dart';
import 'vietnamese_normalizer.dart';

typedef TrackCredit = ({String title, String artist});

class CleanedTrackMeta {
  final TrackCredit primary;
  final TrackCredit? alternate;

  /// `true` nếu tên nghệ sĩ được tách trực tiếp từ tiêu đề (VD: `"Bài Hát - Ca Sĩ"`),
  /// `false` nếu chỉ lấy từ tên kênh uploader (có thể là kênh reup).
  final bool artistFromTitle;

  const CleanedTrackMeta(
    this.primary, [
    this.alternate,
    this.artistFromTitle = false,
  ]);

  String get title => primary.title;
  String get artist => primary.artist;
  List<TrackCredit> get credits => [primary, ?alternate];
}

class TrackMetadataCleaner {
  static final _creditSeparator = RegExp(r'\s+-\s+|\s*[–—|]\s*');
  static final _annotations = RegExp(r'\([^()]*\)|\[[^\[\]]*\]|【[^【】]*】');
  static final _albumOrEp = RegExp(
    r'\b(?:album|ep)\b\s+.*$',
    caseSensitive: false,
  );
  static final _trackOrPart = RegExp(
    r'\b(?:track\s*(?:no\.?\s*)?\d+|vol\.?\s*\d+|part\s+\d+)\b',
    caseSensitive: false,
  );
  static final _noise = RegExp(
    r'\b(?:official(?:\s+(?:music\s+video|mv|audio|video|visualizer|lyric\s+video))?|'
    r'music\s+video|visualizer|mv|audio|video|lyrics?(?:\s+video)?|'
    r'vietsub|engsub|karaoke|instrumental|beat|acoustic|live(?:\s+at\s+.*)?|'
    r'bản\s+(?:gốc|chuẩn|full)|nhạc\s+trẻ|mới\s+nhất|hot\s+trend(?:ing)?|'
    r'original(?:\s+(?:mix|version|song))?|full\s+hd|4k|1080p|hd|remix|lo[ -]?fi(?:\s+ver(?:sion)?\.?)?|'
    r'chill|cover|sped?\s*up|speed\s*up|slowed|reverb|nightcore|'
    r'(?:hot\s+)?tik\s*tok|radio\s+edit|extended|full|'
    r'20(?:20|21|22|23|24|25|26))\b|\bprod\.',
    caseSensitive: false,
  );
  static final _speedOrRemixRegex = RegExp(
    r'\b(?:remix|lo[ -]?fi|sped?\s*up|speed\s*up|slowed|reverb|nightcore|acoustic|live|cover)\b',
    caseSensitive: false,
  );
  static final _versionTagRegex = RegExp(
    r'\b(?:remix|rmx|mix|mash ?up|lo ?fi|sped|speed|slowed|reverb|nightcore|'
    r'cover|live|parody|remake|instrumental|karaoke|beat|acoustic|piano|8d|'
    r'loop(?:ed)?|ver(?:sion)?|edit|extended|best part)\b',
  );
  static final _reupUploaderRegex = RegExp(
    r'\b(?:reup|channel|kênh|nhạc|music|audio|lyrics?|chill|lo[ -]?fi|'
    r'media|records?|entertainment|studio|playlist|tiktok|trend|vpop|nhac)\b',
    caseSensitive: false,
  );
  static final _production = RegExp(r'\bprod\.\s*.*$', caseSensitive: false);
  static final _featured = RegExp(
    r'\bf(?:ea)?t(?:\.\s*|\s+).+$',
    caseSensitive: false,
  );
  static final _symbols = RegExp(r"[^\p{L}\p{M}\p{N}\s'’&.-]", unicode: true);
  static final _whitespace = RegExp(r'\s+');
  static final _edges = RegExp(r'^[\s.\-&]+|[\s.\-&]+$');
  static final _artistClues = RegExp(
    r'\bm-tp\b|\b(?:dj|band|orchestra|j97|jack)\b|\s(?:x|&|ft\.?|feat\.?)\s',
    caseSensitive: false,
  );
  static final _vietnameseDiacriticsRegex = RegExp(
    r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩ'
    r'òóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ'
    r'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴÈÉẸẺẼÊỀẾỆỂỄÌÍỊỈĨ'
    r'ÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠÙÚỤỦŨƯỪỨỰỬỮỲÝỴỶỸĐ]',
  );
  static final _cjkOrHangulRegex = RegExp(
    r'[\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uAC00-\uD7AF]',
  );

  /// Nhận diện chuỗi có chứa ký tự tiếng Việt có dấu hay không.
  static bool hasVietnameseDiacritics(String text) =>
      _vietnameseDiacriticsRegex.hasMatch(text);

  /// Nhận diện chuỗi có chứa ký tự tiếng Trung / Nhật / Hàn hay không.
  static bool hasCjkOrHangul(String text) => _cjkOrHangulRegex.hasMatch(text);

  /// Tỷ lệ ký tự CJK/Hangul trên tổng số ký tự chữ cái trong chuỗi.
  static double cjkOrHangulRatio(String text) {
    final letters = RegExp(r'\p{L}', unicode: true).allMatches(text).length;
    if (letters == 0) return 0.0;
    final cjk = _cjkOrHangulRegex.allMatches(text).length;
    return cjk / letters;
  }

  /// Nhận diện bài hát thuộc dạng remix / speed up / slowed / lofi / cover / live.
  static bool isSpeedOrRemix(String text) =>
      _speedOrRemixRegex.hasMatch(text);

  /// Các từ cho biết đây không phải bản thu gốc (remix, cover, live, sped up...).
  static Set<String> versionTags(String title) => _versionTagRegex
      .allMatches(VietnameseNormalizer.normalize(title))
      .map((match) => match[0]!)
      .toSet();

  /// Nhận diện tên uploader giống kênh reup / tổng hợp hơn là tên nghệ sĩ thật.
  static bool isLikelyReupUploader(String uploader) =>
      uploader.trim().isEmpty || _reupUploaderRegex.hasMatch(uploader);

  static CleanedTrackMeta parseTrackMeta(String rawTitle, String rawUploader) {
    final uploader = cleanText(rawUploader);
    final parts = rawTitle
        .split(_creditSeparator)
        .where(
          (part) => !RegExp(
            r'^\s*dj\s+.+\s+remix\s*$',
            caseSensitive: false,
          ).hasMatch(part),
        )
        .map(cleanText)
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) {
      return CleanedTrackMeta(
        (title: rawTitle.trim(), artist: uploader),
        null,
        false,
      );
    }
    if (parts.length == 1) {
      return CleanedTrackMeta(
        (title: parts.first, artist: uploader),
        null,
        false,
      );
    }

    // Xử lý trường hợp có >= 3 phần hoặc tên nghệ sĩ bị lặp ở đầu & cuối tiêu đề
    // VD: "JACK - J97 NGƯỜI DƯNG Album TAM THÁI TỬ - Track No.2 - J97"
    if (parts.length >= 3) {
      final first = parts.first;
      final last = parts.last;
      final middle = parts.sublist(1, parts.length - 1).join(' ').trim();
      final normLast = VietnameseNormalizer.normalize(last);
      final normMiddle = VietnameseNormalizer.normalize(middle);

      // Nếu phần cuối lặp lại ở đầu hoặc cuối phần giữa (tên nghệ sĩ)
      if (normLast.isNotEmpty &&
          (normMiddle.startsWith('$normLast ') ||
              normMiddle.endsWith(' $normLast'))) {
        final strippedTitle = _stripTokenEdge(middle, last);
        final combinedArtist =
            _artistClues.hasMatch(first) &&
                VietnameseNormalizer.normalize(first) != normLast
            ? '$first - $last'
            : last;
        if (strippedTitle.isNotEmpty) {
          return CleanedTrackMeta(
            (title: strippedTitle, artist: combinedArtist),
            (title: strippedTitle, artist: last),
            true,
          );
        }
      }
    }

    var first = parts[0];
    var second = parts[1];

    // Nếu 1 trong 2 phần lặp lại tên phần còn lại ở đầu/cuối, gọt sạch
    final normFirst = VietnameseNormalizer.normalize(first);
    final normSecond = VietnameseNormalizer.normalize(second);
    if (normFirst.isNotEmpty && normSecond.startsWith('$normFirst ')) {
      second = _stripTokenEdge(second, first);
    } else if (normSecond.isNotEmpty && normFirst.startsWith('$normSecond ')) {
      first = _stripTokenEdge(first, second);
    }

    final firstCredit = (title: first, artist: second);
    final secondCredit = (title: second, artist: first);
    // The separator alone cannot distinguish a title from an artist.
    return _artistScore(first, uploader) > _artistScore(second, uploader)
        ? CleanedTrackMeta(secondCredit, firstCredit, true)
        : CleanedTrackMeta(firstCredit, secondCredit, true);
  }

  static String _stripTokenEdge(String source, String token) {
    final escaped = RegExp.escape(token.trim());
    return source
        .replaceFirst(RegExp('^$escaped\\s+', caseSensitive: false), '')
        .replaceFirst(RegExp('\\s+$escaped\$', caseSensitive: false), '')
        .trim();
  }

  static String cleanText(String value) => value
      .replaceAllMapped(
        _annotations,
        (match) => _noise.hasMatch(match[0]!) ||
                _featured.hasMatch(match[0]!) ||
                _trackOrPart.hasMatch(match[0]!) ||
                _albumOrEp.hasMatch(match[0]!)
            ? ' '
            : match[0]!,
      )
      .replaceFirst(_production, '')
      .replaceFirst(_featured, '')
      .replaceAll(_albumOrEp, ' ')
      .replaceAll(_trackOrPart, ' ')
      .replaceAll(_noise, ' ')
      .replaceAll(_symbols, ' ')
      .replaceAll(_whitespace, ' ')
      .replaceAll(_edges, '');

  static double _artistScore(String label, String uploader) {
    final similarity = VietnameseNormalizer.matchScore(label, uploader);
    return (similarity >= 0.8 ? similarity * 3 : 0) +
        (_artistClues.hasMatch(label) ? 1 : 0);
  }
}

final _mixKeyword = RegExp(
  r'\b(?:mash ?up|non ?stop|(?:mega ?)?mix|lien khuc|tuyen tap|playlist|'
  r'list nhac|nhac tap|[12]\s*h|[36]0 phut)\b|\btop\s',
);

bool isMashupOrMixTrack(Track track, {List<MixChapter>? chapters}) =>
    track.duration >= const Duration(minutes: 10) ||
    _mixKeyword.hasMatch(VietnameseNormalizer.normalize(track.title)) ||
    (chapters ??
                MixChapterParser.parse(
                  track.description,
                  duration: track.duration,
                ))
            .length >=
        2;
