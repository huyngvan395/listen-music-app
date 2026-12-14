import 'web_audio_clock_stub.dart'
    if (dart.library.js_interop) 'web_audio_clock_web.dart' as impl;

class WebAudioClockSnapshot {
  final Duration position;
  final Duration? duration;
  final bool paused;
  final bool waiting;
  final int readyState;
  final double playbackRate;

  const WebAudioClockSnapshot({
    required this.position,
    required this.duration,
    required this.paused,
    required this.waiting,
    required this.readyState,
    required this.playbackRate,
  });

  static WebAudioClockSnapshot? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('|');
    if (parts.length < 6) return null;
    final posMs = int.tryParse(parts[0]);
    final durMs = int.tryParse(parts[1]);
    final paused = parts[2] == '1';
    final waiting = parts[3] == '1';
    final readyState = int.tryParse(parts[4]) ?? 0;
    final rate = double.tryParse(parts[5]) ?? 1.0;
    if (posMs == null || durMs == null) return null;
    return WebAudioClockSnapshot(
      position: Duration(milliseconds: posMs < 0 ? 0 : posMs),
      duration: durMs > 0 ? Duration(milliseconds: durMs) : null,
      paused: paused,
      waiting: waiting,
      readyState: readyState,
      playbackRate: rate > 0 ? rate : 1.0,
    );
  }
}

WebAudioClockSnapshot? readWebAudioClock() => impl.readWebAudioClock();
