import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:listen_music_app/core/utils/waveform_aligner.dart';

/// Biên độ ngẫu nhiên nhưng cố định theo [seed], đổi khoảng 3 lần mỗi giây.
double Function(double) _song(int seed) {
  final random = Random(seed);
  final levels = [for (var i = 0; i < 1500; i++) 40 + random.nextDouble() * 90];
  return (seconds) {
    final p = (seconds * 3).clamp(0.0, levels.length - 2.0);
    final i = p.floor();
    return levels[i] + (levels[i + 1] - levels[i]) * (p - i);
  };
}

Waveform _record(double Function(double) at, double seconds) => (
  samples: [for (var i = 0; i < 1800; i++) at((i + 0.5) * seconds / 1800)],
  duration: Duration(milliseconds: (seconds * 1000).round()),
);

void main() {
  final song = _song(1);
  final original = _record(song, 200);

  test('finds the intro added to the playing recording', () async {
    final withIntro = _record((t) => t < 12.5 ? 5 : song(t - 12.5), 212.5);
    final found = (await WaveformAligner.align(original, withIntro))!;
    expect(
      found.toPlaying(const Duration(seconds: 100)).inMilliseconds,
      closeTo(112500, 150),
    );
  });

  test('finds the tempo of a sped up recording with a trimmed start', () async {
    final spedUp = _record((t) => song(t * 1.25 + 6), 150);
    expect(await WaveformAligner.align(original, spedUp), isNull);
    final found = (await WaveformAligner.alignSpeed(original, spedUp))!;
    expect(found.rate, closeTo(1.25, 0.002));
    for (final second in [20, 100, 180]) {
      expect(
        found.toPlaying(Duration(seconds: second)).inMilliseconds,
        closeTo((second - 6) / 1.25 * 1000, 250),
      );
    }
  });

  test('rejects a loop that fits several positions equally well', () async {
    final looped = _record((t) => song(t % 16), 200);
    final excerpt = _record((t) => song((t + 40) % 16), 90);
    expect(await WaveformAligner.align(looped, excerpt), isNull);
    expect(await WaveformAligner.alignSpeed(looped, excerpt), isNull);
  });

  test('rejects a different song and unusable data', () async {
    final other = _record(_song(2), 205);
    expect(await WaveformAligner.align(original, other), isNull);
    expect(await WaveformAligner.alignSpeed(original, other), isNull);
    final silent = _record((_) => 10, 200);
    expect(await WaveformAligner.align(original, silent), isNull);
    expect(await WaveformAligner.alignSpeed(original, silent), isNull);
  });
}
