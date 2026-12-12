import '../models/track.dart';
import 'mix_chapter_parser.dart';
import 'vietnamese_normalizer.dart';

typedef TrackCredit = ({String title, String artist});

class CleanedTrackMeta {
  final TrackCredit primary;
  final TrackCredit? alternate;

  const CleanedTrackMeta(this.primary, [this.alternate]);

  String get title => primary.title;
  String get artist => primary.artist;
  List<TrackCredit> get credits => [primary, ?alternate];
}

class TrackMetadataCleaner {
  static final _creditSeparator = RegExp(r'\s+-\s+|\s*[–—|]\s*');
  static final _annotations = RegExp(r'\([^()]*\)|\[[^\[\]]*\]');
  static final _noise = RegExp(
    r'\b(?:official|mv|audio|video|lyrics?|remix|lo[ -]?fi(?:\s+ver(?:sion)?\.?)?|'
    r'chill|cover|sped?\s*up|speed\s*up|slowed|reverb|(?:hot\s+)?tik\s*tok|full|'
    r'20(?:23|24|25|26))\b|\bprod\.',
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
    r'\bm-tp\b|\b(?:dj|band|orchestra)\b|\s(?:x|&|ft\.?|feat\.?)\s',
    caseSensitive: false,
  );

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
    if (parts.length < 2) {
      return CleanedTrackMeta((
        title: parts.firstOrNull ?? rawTitle.trim(),
        artist: uploader,
      ));
    }

    final first = parts[0];
    final second = parts[1];
    final firstCredit = (title: first, artist: second);
    final secondCredit = (title: second, artist: first);
    // The separator alone cannot distinguish a title from an artist.
    return _artistScore(first, uploader) > _artistScore(second, uploader)
        ? CleanedTrackMeta(secondCredit, firstCredit)
        : CleanedTrackMeta(firstCredit, secondCredit);
  }

  static String cleanText(String value) => value
      .replaceAllMapped(
        _annotations,
        (match) => _noise.hasMatch(match[0]!) || _featured.hasMatch(match[0]!)
            ? ' '
            : match[0]!,
      )
      .replaceFirst(_production, '')
      .replaceFirst(_featured, '')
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
