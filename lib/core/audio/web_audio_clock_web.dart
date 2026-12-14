import 'dart:js_interop';

import 'web_audio_clock.dart';

@JS('__soundwaveReadClock')
external JSFunction? get _readClockFn;

WebAudioClockSnapshot? readWebAudioClock() {
  final fn = _readClockFn;
  if (fn == null) return null;
  final raw = (fn.callAsFunction() as JSString?)?.toDart;
  return WebAudioClockSnapshot.parse(raw);
}
