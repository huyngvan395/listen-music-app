import 'package:flutter_test/flutter_test.dart';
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
  });
}
