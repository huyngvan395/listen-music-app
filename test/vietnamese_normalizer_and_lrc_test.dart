import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/audio/web_audio_clock.dart';
import 'package:listen_music_app/core/utils/lrc_parser.dart';
import 'package:listen_music_app/core/utils/vietnamese_normalizer.dart';

void main() {
  group('VietnameseNormalizer', () {
    test('normalizes Vietnamese diacritics and đ/Đ accurately', () {
      expect(
        VietnameseNormalizer.normalize('Sơn Tùng M-TP - Chạy Ngay Đi'),
        'son tung m tp chay ngay di',
      );
      expect(
        VietnameseNormalizer.normalize('Đen Vâu ft. Nguyên Thảo'),
        'den vau ft nguyen thao',
      );
    });

    test('matches unaccented query against accented Vietnamese title & artist', () {
      final score1 = VietnameseNormalizer.matchScore(
        'son tung',
        'Sơn Tùng M-TP - Chạy Ngay Đi',
      );
      final score2 = VietnameseNormalizer.matchScore(
        'chay ngay di',
        'Chạy Ngay Đi',
      );
      expect(score1, greaterThan(0.8));
      expect(score2, equals(1.0));
    });

    test('tolerates minor typos in search query', () {
      final typoScore = VietnameseNormalizer.matchScore(
        'chay ngy di',
        'Chạy Ngay Đi',
      );
      expect(typoScore, greaterThan(0.5));
    });
  });

  group('LrcParser', () {
    test('parses timestamps and determines active line index', () {
      const sampleLrc = '''[00:02.00]Từng phút cứ thế trôi qua thật nhanh
[00:06.50]Ánh mắt ấy vẫn còn vương trên mi
[00:11.00]Chạy ngay đi''';

      final lines = LrcParser.parse(sampleLrc);
      expect(lines.length, 3);
      expect(lines[0].timestamp, const Duration(seconds: 2));
      expect(lines[1].timestamp, const Duration(seconds: 6, milliseconds: 500));
      expect(
        LrcParser.activeIndexAt(lines, const Duration(seconds: 7)),
        1,
      );
      expect(
        LrcParser.activeIndexAt(lines, const Duration(seconds: 12)),
        2,
      );
    });

    test(
      'converts 1/2/3-digit fractions, multi-timestamps, offset tag, and filters NetEase credits',
      () {
        const lrc = '''[offset:+500]
[00:01.00]作词 : Tác giả A
[00:02.00]作曲 : Nhạc sĩ B
[00:03.00]Lyricist : Someone
[00:15.20][01:22.40]Điệp khúc
[01:23.45]Dòng hai chữ số
[01:23.5]Dòng một chữ số''';

        final lines = LrcParser.parse(lrc);
        expect(lines.length, 4);
        // Theo chuẩn LRC quốc tế, [offset:+500] nghĩa là lời chạy sớm hơn 500ms
        // [00:15.20] - 500ms = 14700ms
        expect(lines[0].timestamp.inMilliseconds, 14700);
        expect(lines[0].text, 'Điệp khúc');
        // [01:22.40] - 500ms = 81900ms
        expect(lines[1].timestamp.inMilliseconds, 81900);
        // [01:23.45] - 500ms = 82950ms
        expect(lines[2].timestamp.inMilliseconds, 82950);
        // [01:23.5] - 500ms = 83000ms
        expect(lines[3].timestamp.inMilliseconds, 83000);

        // Without offset tag: [01:23.45] == 83450ms, [01:23.5] == 83500ms
        final noOffset = LrcParser.parse(
          '[01:23.45]A\n[01:23.5]B',
        );
        expect(noOffset[0].timestamp.inMilliseconds, 83450);
        expect(noOffset[1].timestamp.inMilliseconds, 83500);

        // Hỗ trợ định dạng dấu hai chấm [mm:ss:xx] và lọc bỏ thông báo thuần nhạc NetEase
        final colonAndInstrumental = LrcParser.parse(
          '[00:00.00]纯音乐，请欣赏\n[01:23:45]Dòng dùng dấu hai chấm',
        );
        expect(colonAndInstrumental.length, 1);
        expect(colonAndInstrumental.single.timestamp.inMilliseconds, 83450);
        expect(colonAndInstrumental.single.text, 'Dòng dùng dấu hai chấm');
      },
    );
  });

  group('WebAudioClockSnapshot', () {
    test('parses real-time browser HTMLAudioElement clock snapshot', () {
      final snap = WebAudioClockSnapshot.parse('12345|215000|0|0|4|1.25');
      expect(snap, isNotNull);
      expect(snap!.position, const Duration(milliseconds: 12345));
      expect(snap.duration, const Duration(milliseconds: 215000));
      expect(snap.paused, isFalse);
      expect(snap.waiting, isFalse);
      expect(snap.readyState, 4);
      expect(snap.playbackRate, 1.25);
      expect(WebAudioClockSnapshot.parse(null), isNull);
    });
  });
}
