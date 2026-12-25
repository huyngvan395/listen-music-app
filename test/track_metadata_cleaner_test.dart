import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/utils/track_metadata_cleaner.dart';

void main() {
  test(
    'cleans release tags and extracts a Vietnamese artist credit from the title',
    () {
      final result = TrackMetadataCleaner.parseTrackMeta(
        '🌙 Thiên Thần (Official MV) - Hà Nhi x Khắc Việt [Lyrics] | Hot TikTok 2025',
        'Kênh Reup',
      );
      expect(result.title, 'Thiên Thần');
      expect(result.artist, 'Hà Nhi x Khắc Việt');
    },
  );

  test('recognizes the artist-first order and keeps M-TP together', () {
    final result = TrackMetadataCleaner.parseTrackMeta(
      'Sơn Tùng M-TP - Chạy Ngay Đi Remix Lofi Ver 2024 (Slowed Reverb)',
      'Kênh Reup',
    );
    expect(result.primary, (title: 'Chạy Ngay Đi', artist: 'Sơn Tùng M-TP'));
    expect(result.alternate, (title: 'Sơn Tùng M-TP', artist: 'Chạy Ngay Đi'));
  });

  test('preserves a real title qualifier and removes a producer credit', () {
    final result = TrackMetadataCleaner.parseTrackMeta(
      'Đường Về (Phần 2) Cover Speed Up Full - DJ An Remix | Prod. Bình 2026',
      'An Official',
    );
    expect(result.title, 'Đường Về Phần 2');
    expect(result.artist, 'An');
  });

  test('does not read an "Original" tag as part of the artist', () {
    final result = TrackMetadataCleaner.parseTrackMeta(
      'LẠ LÙNG - Vũ. (Original)',
      'Vũ.',
    );
    expect(result.primary, (title: 'LẠ LÙNG', artist: 'Vũ'));
  });

  test('still removes featured artist tags from recording lookups', () {
    final result = TrackMetadataCleaner.parseTrackMeta(
      'Đường Về (feat. Bình)',
      'An ft. Bình',
    );
    expect(result.primary, (title: 'Đường Về', artist: 'An'));
  });

  test('cleans noisy SoundCloud album/track tags and repeated artist names', () {
    final result = TrackMetadataCleaner.parseTrackMeta(
      'JACK - J97 NGƯỜI DƯNG Album TAM THÁI TỬ - Track No.2 - J97',
      'Đăng Quý',
    );
    expect(result.title, 'NGƯỜI DƯNG');
    expect(result.artist.toUpperCase(), contains('J97'));
    expect(TrackMetadataCleaner.hasVietnameseDiacritics(result.title), isTrue);
    expect(
      TrackMetadataCleaner.hasVietnameseDiacritics('Give my gods a try'),
      isFalse,
    );
  });
}
