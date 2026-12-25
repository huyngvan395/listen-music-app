import 'dart:math';

import 'package:flutter/foundation.dart';

/// Biên độ âm thanh theo thời gian của một bản thu (SoundCloud trả ~1800 mẫu/bài).
typedef Waveform = ({List<double> samples, Duration duration});

/// Quan hệ thời gian giữa bản đang phát và bản đối chiếu:
/// `reference = rate * playing + offset`.
class WaveformAlignment {
  final double rate;
  final Duration offset;
  final double score;

  const WaveformAlignment({
    required this.rate,
    required this.offset,
    required this.score,
  });

  /// Đổi một mốc trên bản đối chiếu sang mốc tương ứng của bản đang phát.
  Duration toPlaying(Duration reference) => Duration(
    microseconds: ((reference - offset).inMicroseconds / rate).round(),
  );
}

/// So khớp hai bản thu bằng tương quan chéo của đường bao biên độ.
///
/// Đo trên các bài thật: hai bài khác nhau đạt tối đa ~0.23 khi cùng tốc độ và
/// ~0.31 khi dò tốc độ, còn cùng một bản nhạc thường đạt 0.5-1.0.
class WaveformAligner {
  static const _step = 0.1;
  static const _minScore = 0.40;
  static const _minSpeedScore = 0.45;

  /// Nhạc lặp vòng khớp gần như nhau ở nhiều vị trí: khi đó đỉnh cao nhất chỉ hơn
  /// đỉnh thứ nhì ~0.08, còn vị trí đúng thường hơn ít nhất 0.15.
  static const _minLead = 0.10;
  static const _minRate = 0.70;
  static const _maxRate = 1.50;
  static const _speedWindow = 400;

  /// Tìm độ lệch khi hai bản cùng tốc độ.
  static Future<WaveformAlignment?> align(
    Waveform reference,
    Waveform playing,
  ) => compute(_align, (reference, playing));

  /// Tìm cả tốc độ lẫn độ lệch (speed up, slowed, nightcore...).
  static Future<WaveformAlignment?> alignSpeed(
    Waveform reference,
    Waveform playing,
  ) => compute(_alignSpeed, (reference, playing));

  static WaveformAlignment? _align((Waveform, Waveform) input) {
    final a = _highPass(_envelope(input.$1));
    final b = _highPass(_envelope(input.$2));
    final overlap = (min(a.length, b.length) * 0.6).floor();
    if (overlap < 100) return null;
    final best = _bestLag(
      a,
      b,
      minLag: overlap - b.length,
      maxLag: a.length - overlap,
      minOverlap: overlap,
    );
    return _result(a, b, 1, best, _minScore, overlap);
  }

  static Future<WaveformAlignment?> _alignSpeed(
    (Waveform, Waveform) input,
  ) async {
    final source = _envelope(input.$1);
    final b = _highPass(_envelope(input.$2));
    final window = min(_speedWindow, (b.length * 0.6).floor());
    if (window < 100) return null;
    final from = (b.length - window) ~/ 2;

    // Dò thô trên một đoạn ngắn: đoạn càng dài thì sai số tốc độ càng làm lệch pha.
    var coarseRate = 1.0;
    var coarse = (lag: 0, score: -1.0);
    const coarseStep = 0.005;
    final steps = ((_maxRate - _minRate) / coarseStep).round();
    for (var i = 0; i <= steps; i++) {
      final rate = _minRate + i * coarseStep;
      final a = _highPass(_stretch(source, rate));
      final found = _bestLag(
        a,
        b,
        from: from,
        to: from + window,
        minLag: -from,
        maxLag: a.length - from - window,
        minOverlap: (window * 0.9).floor(),
      );
      if (found.score > coarse.score) {
        coarse = found;
        coarseRate = rate;
      }
      // compute() trên Web chạy ngay luồng giao diện nên phải nhường khung hình.
      if (kIsWeb) await Future<void>.delayed(Duration.zero);
    }

    var rate = coarseRate;
    var best = (lag: 0, score: -1.0);
    var bestSource = source;
    for (var i = -12; i <= 12; i++) {
      final candidate = coarseRate + i * 0.0005;
      final a = _highPass(_stretch(source, candidate));
      final found = _bestLag(
        a,
        b,
        minLag: coarse.lag - 15,
        maxLag: coarse.lag + 15,
        minOverlap: (min(a.length, b.length) * 0.5).floor(),
      );
      if (found.score > best.score) {
        best = found;
        bestSource = a;
        rate = candidate;
      }
      if (kIsWeb) await Future<void>.delayed(Duration.zero);
    }
    return _result(
      bestSource,
      b,
      rate,
      best,
      _minSpeedScore,
      (min(bestSource.length, b.length) * 0.5).floor(),
    );
  }

  static WaveformAlignment? _result(
    Float64List a,
    Float64List b,
    double rate,
    ({int lag, double score}) best,
    double minScore,
    int minOverlap,
  ) {
    if (best.score < minScore) return null;
    final runnerUp = _bestLag(
      a,
      b,
      minLag: minOverlap - b.length,
      maxLag: a.length - minOverlap,
      minOverlap: minOverlap,
      awayFrom: best.lag,
    );
    if (best.score - runnerUp.score < _minLead) return null;
    return WaveformAlignment(
      rate: rate,
      offset: Duration(milliseconds: (best.lag * _step * rate * 1000).round()),
      score: best.score,
    );
  }

  /// Nội suy về lưới thời gian đều `_step` giây.
  static Float64List _envelope(Waveform wave) {
    final samples = wave.samples;
    final seconds = wave.duration.inMilliseconds / 1000;
    if (samples.length < 2 || seconds <= 0) return Float64List(0);
    final perSample = seconds / samples.length;
    final out = Float64List((seconds / _step).floor());
    for (var i = 0; i < out.length; i++) {
      out[i] = _sampleAt(samples, (i + 0.5) * _step / perSample - 0.5);
    }
    return out;
  }

  static Float64List _stretch(Float64List source, double rate) {
    final out = Float64List((source.length / rate).floor());
    for (var i = 0; i < out.length; i++) {
      out[i] = _sampleAt(source, i * rate);
    }
    return out;
  }

  static double _sampleAt(List<double> samples, double position) {
    final p = position.clamp(0.0, samples.length - 1.0);
    final index = p.floor();
    final next = min(index + 1, samples.length - 1);
    return samples[index] + (samples[next] - samples[index]) * (p - index);
  }

  /// Bỏ âm lượng nền (trung bình ~4 giây) để chỉ còn nhịp lên xuống của bài.
  static Float64List _highPass(Float64List input) {
    const radius = 20;
    final n = input.length;
    final sums = Float64List(n + 1);
    for (var i = 0; i < n; i++) {
      sums[i + 1] = sums[i] + input[i];
    }
    final out = Float64List(n);
    var energy = 0.0;
    for (var i = 0; i < n; i++) {
      final a = max(0, i - radius);
      final b = min(n, i + radius + 1);
      out[i] = input[i] - (sums[b] - sums[a]) / (b - a);
      energy += out[i] * out[i];
    }
    final deviation = n == 0 ? 0.0 : sqrt(energy / n);
    if (deviation == 0) return out;
    for (var i = 0; i < n; i++) {
      out[i] = (out[i] / deviation).clamp(-3.0, 3.0);
    }
    return out;
  }

  /// Độ trễ có tương quan chuẩn hóa cao nhất, với `a[i + lag] ~ b[i]`.
  static ({int lag, double score}) _bestLag(
    Float64List a,
    Float64List b, {
    int from = 0,
    int? to,
    required int minLag,
    required int maxLag,
    required int minOverlap,
    int? awayFrom,
  }) {
    final end = to ?? b.length;
    var bestLag = 0;
    var bestScore = -1.0;
    for (var lag = minLag; lag <= maxLag; lag++) {
      if (awayFrom != null && (lag - awayFrom).abs() <= 10) continue;
      final start = max(from, -lag);
      final stop = min(end, a.length - lag);
      if (stop - start < minOverlap) continue;
      var dot = 0.0;
      var energyA = 0.0;
      var energyB = 0.0;
      for (var i = start; i < stop; i++) {
        final x = a[i + lag];
        final y = b[i];
        dot += x * y;
        energyA += x * x;
        energyB += y * y;
      }
      if (energyA == 0 || energyB == 0) continue;
      final score = dot / sqrt(energyA * energyB);
      if (score > bestScore) {
        bestScore = score;
        bestLag = lag;
      }
    }
    return (lag: bestLag, score: bestScore);
  }
}
