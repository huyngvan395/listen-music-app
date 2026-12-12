import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/models/track.dart';
import 'package:listen_music_app/core/utils/duration_formatter.dart';
import 'package:listen_music_app/core/utils/mix_chapter_parser.dart';
import 'package:listen_music_app/core/utils/track_metadata_cleaner.dart';

void main() {
  test('formats durations in MM:SS or H:MM:SS', () {
    const cases = [
      (Duration.zero, '00:00'),
      (Duration(seconds: -1), '00:00'),
      (Duration(microseconds: -10), '00:00'),
      (Duration(seconds: 20), '00:20'),
      (Duration(minutes: 3, seconds: 45), '03:45'),
      (Duration(minutes: 59, seconds: 59), '59:59'),
      (Duration(hours: 1), '1:00:00'),
      (Duration(minutes: 66, seconds: 41), '1:06:41'),
      (Duration(minutes: 124, seconds: 38), '2:04:38'),
    ];
    for (final (duration, formatted) in cases) {
      expect(formatDuration(duration), formatted, reason: duration.toString());
    }
  });

  test('parses, sorts and deduplicates timestamps across tracklist styles', () {
    final chapters = MixChapterParser.parse('''
Tracklist
1:06:41 Bài cuối
• Tên bài - 04:15
1. 00:00 - Mở đầu
[02:03] Bài thứ hai
2. [00:08:58] Tên nghệ sĩ - Tên bài
1979 [50:00]
04:15 Dòng trùng
99:99 Không hợp lệ
1:64:01 Không hợp lệ
00:12 https://example.test
00:21 -
2:00:00 Bằng thời lượng
3:12:20 Quá thời lượng
''', duration: const Duration(hours: 2));

    expect(chapters.map((chapter) => formatDuration(chapter.startTime)), [
      '00:00',
      '02:03',
      '04:15',
      '08:58',
      '50:00',
      '1:06:41',
    ]);
    expect(chapters.map((chapter) => chapter.title), [
      'Mở đầu',
      'Bài thứ hai',
      'Tên bài',
      'Tên nghệ sĩ - Tên bài',
      '1979',
      'Bài cuối',
    ]);
  });

  test('finds a chapter at its exact boundary and after seeking backward', () {
    const chapters = [
      MixChapter(Duration(seconds: 3), 'Mở đầu'),
      MixChapter(Duration(minutes: 4, seconds: 15), 'Bài hai'),
    ];
    expect(currentChapterAt(const [], Duration.zero), isNull);
    expect(currentChapterAt(chapters, Duration.zero), isNull);
    expect(
      currentChapterAt(chapters, const Duration(seconds: 255)),
      chapters[1],
    );
    expect(currentChapterAt(chapters, const Duration(hours: 1)), chapters[1]);
    expect(
      currentChapterAt(chapters, const Duration(seconds: 254)),
      chapters[0],
    );
  });

  test(
    'reads arrows, hour separators and trailing parentheses in descriptions',
    () {
      final chapters = MixChapterParser.parse(
        '1. 00:00 Mở đầu\n04:15 -> Bài hai\nBài ba (09:30)\n1:06:41: Bài bốn',
        duration: const Duration(hours: 2),
      );
      expect(chapters.map((chapter) => chapter.title), [
        'Mở đầu',
        'Bài hai',
        'Bài ba',
        'Bài bốn',
      ]);
      expect(chapters.map((chapter) => formatDuration(chapter.startTime)), [
        '00:00',
        '04:15',
        '09:30',
        '1:06:41',
      ]);
    },
  );

  test('finds the most complete tracklist in public comments', () {
    final chapters = MixChapterParser.fromComments([
      'Hay quá 01:12',
      '[00:00] Bài đầu\n[05:00] Bài hai',
      'Tracklist: 00:00 Bài đầu 03:45 Bài hai [06:10] Bài cuối',
    ], duration: const Duration(minutes: 15));
    expect(chapters.map((chapter) => chapter.title), [
      'Bài đầu',
      'Bài hai',
      'Bài cuối',
    ]);
    expect(chapters.last.startTime, const Duration(minutes: 6, seconds: 10));
    expect(chapters.every((chapter) => !chapter.isEstimated), isTrue);
  });

  test('divides a mashup title into evenly spaced, estimated chapters', () {
    final chapters = MixChapterParser.estimateFromTitle(
      'Mashup Lỡ Duyên x Nàng Thơ x Có Chắc Yêu Là Đây',
      duration: const Duration(minutes: 9),
    );
    expect(chapters.map((chapter) => chapter.title), [
      'Lỡ Duyên',
      'Nàng Thơ',
      'Có Chắc Yêu Là Đây',
    ]);
    expect(chapters.map((chapter) => chapter.startTime.inMinutes), [0, 3, 6]);
    expect(chapters.every((chapter) => chapter.isEstimated), isTrue);
    expect(
      MixChapterParser.estimateFromTitle(
        'Nonstop Mix',
        duration: const Duration(hours: 1),
      ),
      isEmpty,
    );
  });

  test('recognizes mix titles and keeps descriptions in saved tracks', () {
    const track = Track(
      id: 'track',
      title: 'Đường Về',
      artist: 'An',
      album: 'Single',
      coverUrl: '',
      audioUrl: '',
      duration: Duration(minutes: 4),
      genre: MusicGenre.vPop,
    );
    expect(isMashupOrMixTrack(track), isFalse);
    expect(
      isMashupOrMixTrack(track.copyWith(duration: const Duration(minutes: 10))),
      isTrue,
    );
    for (final title in [
      'DJ Mix',
      'NoNsToP',
      'Mashup',
      'LIÊN KHÚC',
      'Tuyển tập',
      'Full 1h',
      'Full 2h',
      'Megamix',
      'Playlist',
      'List nhạc chill',
      'Nhạc tập',
      'Top Indie',
      '30 phút',
      '60 phút',
    ]) {
      expect(
        isMashupOrMixTrack(track.copyWith(title: title)),
        isTrue,
        reason: title,
      );
    }
    expect(
      isMashupOrMixTrack(
        track.copyWith(description: '00:00 Mở đầu\n02:10 Bài hai'),
      ),
      isTrue,
    );
    final stored = track.copyWith(description: '[00:00] Mở đầu').toJson();
    expect(Track.fromJson(stored).description, '[00:00] Mở đầu');
    expect(Track.fromJson(stored..remove('description')).description, isNull);
  });
}
