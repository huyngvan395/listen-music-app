import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';

import '../models/resolved_audio.dart';
import '../models/track.dart';
import 'web_audio_clock.dart';

enum AppLoopMode { off, all, one }

enum TrackLoadState {
  idle,
  loading,
  switching,
  ready,
  unavailable,
  failed;

  String? get message => switch (this) {
    unavailable => 'Nguồn chưa cấp luồng phát cho bài hát này.',
    failed => 'Không phát được. Chạm để thử lại.',
    _ => null,
  };
}

class SleepTimerState {
  final Duration? remaining;
  final bool stopAfterCurrentTrack;

  const SleepTimerState({this.remaining, this.stopAfterCurrentTrack = false});

  bool get isActive => remaining != null || stopAfterCurrentTrack;
}

class PositionData {
  final Duration position;
  final Duration bufferedPosition;
  final Duration duration;

  const PositionData({
    required this.position,
    required this.bufferedPosition,
    required this.duration,
  });
}

/// Trình quản lý phát nhạc chính tích hợp `just_audio` + `audio_service`
/// hỗ trợ chạy nền, điều khiển ngoài Lockscreen / Notification, Queue, Speed & Sleep Timer.
class AppAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final AudioPlayer _player;
  late final StreamSubscription<PlaybackState> _playbackEvents;

  final BehaviorSubject<List<Track>> _queueTracksSubject =
      BehaviorSubject.seeded(const []);
  final BehaviorSubject<int> _currentIndexSubject = BehaviorSubject.seeded(-1);
  final BehaviorSubject<bool> _shuffleSubject = BehaviorSubject.seeded(false);
  final BehaviorSubject<AppLoopMode> _loopSubject = BehaviorSubject.seeded(
    AppLoopMode.off,
  );
  final BehaviorSubject<double> _speedSubject = BehaviorSubject.seeded(1.0);
  final BehaviorSubject<SleepTimerState> _sleepTimerSubject =
      BehaviorSubject.seeded(const SleepTimerState());

  final _loadState = BehaviorSubject.seeded(TrackLoadState.idle);
  static const _maxSourcesPerPlay = 3;
  static const _loadBudget = Duration(seconds: 15);
  final _activeDuration = BehaviorSubject<Duration?>.seeded(null);
  final _attemptedUrls = <Uri>{};
  final _switchPosition = BehaviorSubject<Duration?>.seeded(null);
  StreamIterator<ResolvedAudio>? _sources;
  int? _switchingRequest;
  Future<void> _nativeOperation = Future.value();
  final _loadFailure = BehaviorSubject<AudioStreamFailure?>.seeded(null);
  ResolvedAudio? _loadedAudio;
  int _playRequest = 0;
  Timer? _sleepTimer;
  Timer? _positionTicker;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<ProcessingState>? _processingSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration?>? _activeDurationSub;
  StreamSubscription<Duration?>? _switchPosSub;

  final _smoothPositionSubject = BehaviorSubject.seeded(
    const PositionData(
      position: Duration.zero,
      bufferedPosition: Duration.zero,
      duration: Duration.zero,
    ),
  );
  Duration _anchorPosition = Duration.zero;
  DateTime _anchorWallClock = DateTime.now();

  void Function(Track track)? onTrackStarted;
  Stream<ResolvedAudio> Function(Track track)? resolveAudio;
  Future<void> Function(Track track)? preloadAudio;

  AppAudioHandler({AudioPlayer? player}) : _player = player ?? AudioPlayer() {
    _listenToPlayer();
    unawaited(_configureAudioSession());
  }

  Stream<List<Track>> get queueTracksStream => _queueTracksSubject.stream;
  Stream<int> get currentIndexStream => _currentIndexSubject.stream;
  Stream<Track?> get currentTrackStream => Rx.combineLatest2(
    _queueTracksSubject.stream,
    _currentIndexSubject.stream,
    (List<Track> list, int idx) =>
        (idx >= 0 && idx < list.length) ? list[idx] : null,
  );
  Stream<bool> get playingStream => _player.playingStream;
  Stream<ProcessingState> get processingStateStream =>
      _player.processingStateStream;
  Stream<TrackLoadState> get trackLoadStream => _loadState.stream;
  Stream<AudioStreamFailure?> get loadFailureStream => _loadFailure.stream;
  Stream<bool> get shuffleStream => _shuffleSubject.stream;
  Stream<AppLoopMode> get loopModeStream => _loopSubject.stream;
  Stream<double> get speedStream => _speedSubject.stream;
  Stream<SleepTimerState> get sleepTimerStream => _sleepTimerSubject.stream;

  Stream<PositionData> get smoothPositionStream => _smoothPositionSubject.stream;

  Stream<PositionData> get positionDataStream => _smoothPositionSubject.stream;

  List<Track> get currentQueue => _queueTracksSubject.value;
  int get currentIndex => _currentIndexSubject.value;
  Track? get currentTrack {
    final list = currentQueue;
    final idx = currentIndex;
    if (idx >= 0 && idx < list.length) return list[idx];
    return null;
  }

  Future<void> _configureAudioSession() async {
    if (kIsWeb) return;
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _listenToPlayer() {
    _playbackEvents = _player.playbackEventStream
        .map(_transformEvent)
        .listen(playbackState.add);

    final rawPositionStream = kIsWeb
        ? _player.positionStream
        : _player.createPositionStream(
            steps: 1000,
            minPeriod: const Duration(milliseconds: 80),
            maxPeriod: const Duration(milliseconds: 100),
          );

    _positionSub = rawPositionStream.listen(_onRealPosition);
    _playingSub = _player.playingStream.listen((playing) {
      if (playing) {
        _anchorWallClock = DateTime.now();
        _emitSmoothPosition(_anchorPosition);
      } else {
        _freezeAnchorAtCurrent();
      }
    });
    _processingSub = _player.processingStateStream.listen((state) {
      if (state == ProcessingState.buffering ||
          state == ProcessingState.loading) {
        _freezeAnchorAtCurrent();
      } else if (state == ProcessingState.ready && _player.playing) {
        _anchorWallClock = DateTime.now();
      }
      if (state == ProcessingState.completed &&
          _loadState.value == TrackLoadState.ready) {
        _handleTrackCompleted();
      }
    });
    _durationSub = _player.durationStream.listen((_) {
      _emitSmoothPosition(_interpolatedPosition());
    });
    _activeDurationSub = _activeDuration.listen((_) {
      _emitSmoothPosition(_interpolatedPosition());
    });
    _switchPosSub = _switchPosition.listen((resume) {
      if (resume != null) {
        _updateAnchor(resume);
      }
    });

    _positionTicker = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (kIsWeb && _loadState.value == TrackLoadState.ready) {
        final webClock = readWebAudioClock();
        if (webClock != null && webClock.readyState >= 1) {
          _anchorPosition = webClock.position;
          _anchorWallClock = DateTime.now();
          if (!_smoothPositionSubject.isClosed) {
            _smoothPositionSubject.add(
              PositionData(
                position: _switchPosition.value ?? webClock.position,
                bufferedPosition: _player.bufferedPosition,
                duration: webClock.duration ?? _currentTotalDuration(),
              ),
            );
          }
          return;
        }
      }
      if (_isClockAdvancing()) {
        _emitSmoothPosition(_interpolatedPosition());
      }
    });

    _player.errorStream.listen((error) {
      final audio = _loadedAudio;
      if (audio != null) {
        unawaited(_recoverPlayback(_playRequest, audio, error));
      }
    });
  }

  bool _isClockAdvancing() {
    final state = _player.processingState;
    return _loadState.value == TrackLoadState.ready &&
        _player.playing &&
        state != ProcessingState.buffering &&
        state != ProcessingState.loading &&
        state != ProcessingState.completed;
  }

  Duration _currentTotalDuration() {
    return _player.duration ?? _activeDuration.value ?? Duration.zero;
  }

  Duration _interpolatedPosition() {
    final resume = _switchPosition.value;
    if (resume != null) return resume;
    if (!_isClockAdvancing()) return _anchorPosition;

    final elapsedUs = DateTime.now().difference(_anchorWallClock).inMicroseconds;
    final scaledUs = (elapsedUs * _speedSubject.value).round();
    final raw = _anchorPosition + Duration(microseconds: scaledUs);
    final total = _currentTotalDuration();
    if (total > Duration.zero && raw > total) return total;
    return raw < Duration.zero ? Duration.zero : raw;
  }

  void _onRealPosition(Duration pos) {
    if (kIsWeb) {
      final webClock = readWebAudioClock();
      if (webClock != null && webClock.readyState >= 1) {
        _updateAnchor(webClock.position);
        return;
      }
    }
    final interpolated = _interpolatedPosition();
    final diffMs = (pos.inMilliseconds - interpolated.inMilliseconds).abs();
    if (!_player.playing || diffMs >= 150) {
      _updateAnchor(pos);
    }
  }

  void _freezeAnchorAtCurrent() {
    final elapsedUs = DateTime.now().difference(_anchorWallClock).inMicroseconds;
    final scaledUs = (elapsedUs * _speedSubject.value).round();
    final raw = _anchorPosition + Duration(microseconds: scaledUs);
    _updateAnchor(raw);
  }

  void _updateAnchor(Duration position) {
    final total = _currentTotalDuration();
    var clamped = position < Duration.zero ? Duration.zero : position;
    if (total > Duration.zero && clamped > total) clamped = total;
    _anchorPosition = clamped;
    _anchorWallClock = DateTime.now();
    _emitSmoothPosition(clamped);
  }

  void _emitSmoothPosition(Duration position) {
    if (_smoothPositionSubject.isClosed) return;
    _smoothPositionSubject.add(
      PositionData(
        position: _switchPosition.value ?? position,
        bufferedPosition: _player.bufferedPosition,
        duration: _currentTotalDuration(),
      ),
    );
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    if (currentIndex < 0) return PlaybackState();
    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (_player.playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: _player.playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: currentIndex >= 0 ? currentIndex : null,
    );
  }

  Future<void> setQueueAndPlay(
    List<Track> tracks, {
    int initialIndex = 0,
  }) async {
    if (tracks.isEmpty) return;
    final safeIndex = initialIndex.clamp(0, tracks.length - 1);
    _queueTracksSubject.add(List<Track>.from(tracks));
    queue.add(tracks.map(_toMediaItem).toList());
    await _playAtIndex(safeIndex);
  }

  Future<void> playTrack(Track track) async {
    final existingIdx = currentQueue.indexWhere((t) => t.id == track.id);
    if (existingIdx != -1) {
      await _playAtIndex(existingIdx);
      return;
    }
    final updated = [track, ...currentQueue];
    await setQueueAndPlay(updated, initialIndex: 0);
  }

  Future<void> addToQueue(Track track) async {
    final updated = List<Track>.from(currentQueue);
    if (!updated.any((t) => t.id == track.id)) {
      updated.add(track);
      _queueTracksSubject.add(updated);
      queue.add(updated.map(_toMediaItem).toList());
      _preloadNext();
    }
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    final list = List<Track>.from(currentQueue);
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= list.length) return;

    final current = currentTrack;
    final moved = list.removeAt(oldIndex);
    list.insert(newIndex, moved);

    _queueTracksSubject.add(list);
    queue.add(list.map(_toMediaItem).toList());

    if (current != null) {
      final newIdx = list.indexWhere((t) => t.id == current.id);
      _currentIndexSubject.add(newIdx);
    }
    _preloadNext();
  }

  Future<void> removeTrackAt(int index) async {
    final list = List<Track>.from(currentQueue);
    if (index < 0 || index >= list.length) return;
    final wasCurrent = index == currentIndex;
    list.removeAt(index);
    _queueTracksSubject.add(list);
    queue.add(list.map(_toMediaItem).toList());

    if (list.isEmpty) {
      _currentIndexSubject.add(-1);
      await stop();
      return;
    }

    if (wasCurrent) {
      final nextIdx = index.clamp(0, list.length - 1);
      await _playAtIndex(nextIdx);
    } else if (index < currentIndex) {
      _currentIndexSubject.add(currentIndex - 1);
    }
    _preloadNext();
  }

  Future<void> _playAtIndex(int index) async {
    final list = currentQueue;
    if (index < 0 || index >= list.length) return;

    final request = ++_playRequest;
    final track = list[index];
    _cancelSources();
    _attemptedUrls.clear();
    _switchPosition.add(null);
    _loadedAudio = null;
    _loadFailure.add(null);
    _activeDuration.add(null);
    _updateAnchor(Duration.zero);
    _loadState.add(TrackLoadState.loading);
    _currentIndexSubject.add(index);
    mediaItem.add(_toMediaItem(track));

    try {
      await _runNative(request, _player.stop);
      if (request != _playRequest) return;
      _sources = StreamIterator(
        resolveAudio?.call(track) ?? _audiusOnly(track),
      );
      if (await _openSources(track, request) && request == _playRequest) {
        unawaited(_startPlaying(request));
      }
    } catch (error) {
      if (request == _playRequest) {
        _recordFailure(AudioStreamFailure.from(error));
        _loadState.add(TrackLoadState.failed);
      }
    }
  }

  Future<bool> _openSources(
    Track track,
    int request, {
    Duration position = Duration.zero,
  }) async {
    final sources = _sources;
    if (sources == null) return false;
    try {
      while (request == _playRequest &&
          _attemptedUrls.length < _maxSourcesPerPlay &&
          await sources.moveNext()) {
        if (request != _playRequest) return false;
        final source = sources.current;
        if (!_attemptedUrls.add(source.url)) continue;
        if (await _load(track, source, request, position)) return true;
        if (request != _playRequest) return false;
      }
    } catch (error) {
      if (request != _playRequest) return false;
      _recordFailure(AudioStreamFailure.from(error));
    }
    if (request == _playRequest) {
      _cancelSources();
      if (_loadFailure.value == null) {
        _loadFailure.add(const AudioStreamFailure('No stream'));
      }
      _loadState.add(
        _attemptedUrls.isEmpty && _loadFailure.value?.detail == 'No stream'
            ? TrackLoadState.unavailable
            : TrackLoadState.failed,
      );
    }
    return false;
  }

  void _cancelSources() {
    final sources = _sources;
    _sources = null;
    if (sources != null) unawaited(sources.cancel());
  }

  Future<T?> _runNative<T>(int request, Future<T> Function() operation) {
    final result = _nativeOperation.then<T?>((_) async {
      if (request != _playRequest) return null;
      return operation();
    });
    _nativeOperation = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Stream<ResolvedAudio> _audiusOnly(Track track) async* {
    final uri = track.audiusStream;
    if (uri != null) yield ResolvedAudio(track: track, url: uri);
  }

  Future<bool> _load(
    Track original,
    ResolvedAudio audio,
    int request,
    Duration position,
  ) async {
    try {
      // Trên Web gắn fragment để soundwave_hls.js nhận diện chính xác phần tử <audio>
      // chính (cả MP3 progressive lẫn HLS) phục vụ đọc đồng hồ currentTime thực tế.
      final url = kIsWeb
          ? audio.url.replace(
              fragment: audio.isHls ? 'soundwave-main-hls' : 'soundwave-main',
            )
          : audio.url;
      final source = audio.isHls && !url.path.toLowerCase().endsWith('.m3u8')
          ? HlsAudioSource(url)
          : AudioSource.uri(url);
      final duration = await _runNative(request, () async {
        try {
          return await _player
              .setAudioSource(source, initialPosition: position)
              .timeout(_loadBudget);
        } on TimeoutException {
          await _player.stop();
          rethrow;
        }
      });
      if (request != _playRequest) return false;
      final expected = audio.track.duration;
      final tolerance = Duration(
        milliseconds: (expected.inMilliseconds * 0.12).round(),
      );
      final margin = tolerance > const Duration(seconds: 10)
          ? tolerance
          : const Duration(seconds: 10);
      if (duration != null &&
          duration > Duration.zero &&
          duration + margin < expected) {
        _recordFailure(const AudioStreamFailure('Incomplete stream'));
        return false;
      }
      await _player.setSpeed(_speedSubject.value);
      if (request != _playRequest) return false;

      final track = audio.track.copyWith(
        id: original.id,
        duration: duration != null && duration > Duration.zero
            ? duration
            : expected,
      );
      final updated = List<Track>.from(currentQueue);
      updated[currentIndex] = track;
      _queueTracksSubject.add(updated);
      queue.add(updated.map(_toMediaItem).toList());
      _loadedAudio = audio;
      _loadFailure.add(null);
      _activeDuration.add(track.duration);
      mediaItem.add(_toMediaItem(track));
      _loadState.add(TrackLoadState.ready);
      _switchPosition.add(null);
      if (position == Duration.zero) onTrackStarted?.call(track);
      _preloadNext();
      return true;
    } catch (error) {
      if (request == _playRequest) {
        _recordFailure(AudioStreamFailure.from(error));
      }
      return false;
    }
  }

  void _recordFailure(AudioStreamFailure failure) {
    final current = _loadFailure.value;
    if (current?.statusCode == 403 ||
        (current?.statusCode != null && failure.statusCode == null)) {
      return;
    }
    if (failure.detail == 'No stream' && current != null) return;
    _loadFailure.add(failure);
  }

  Future<void> _startPlaying(int request) async {
    if (request != _playRequest) return;
    final audio = _loadedAudio;
    try {
      await _player.play();
    } catch (error) {
      if (audio != null) await _recoverPlayback(request, audio, error);
    }
  }

  Future<void> _recoverPlayback(
    int request,
    ResolvedAudio audio,
    Object error,
  ) async {
    final track = currentTrack;
    if (track == null ||
        request != _playRequest ||
        !identical(_loadedAudio, audio) ||
        _switchingRequest == request ||
        _loadState.value != TrackLoadState.ready) {
      return;
    }
    final position = _player.position;
    _switchingRequest = request;
    _switchPosition.add(position);
    _recordFailure(AudioStreamFailure.from(error));
    _loadedAudio = null;
    _loadState.add(TrackLoadState.switching);
    var opened = false;
    try {
      await _runNative(request, _player.pause);
      if (request == _playRequest) {
        opened = await _openSources(track, request, position: position);
      }
    } catch (error) {
      if (request == _playRequest) {
        _cancelSources();
        _recordFailure(AudioStreamFailure.from(error));
        _loadState.add(TrackLoadState.failed);
      }
    } finally {
      if (_switchingRequest == request) _switchingRequest = null;
    }
    if (opened && request == _playRequest) unawaited(_startPlaying(request));
  }

  void _preloadNext() {
    final preload = preloadAudio;
    final list = currentQueue;
    final index = currentIndex;
    if (preload == null ||
        list.length < 2 ||
        index < 0 ||
        _loadState.value != TrackLoadState.ready ||
        _shuffleSubject.value ||
        _loopSubject.value == AppLoopMode.one) {
      return;
    }
    final next = index + 1;
    if (next < list.length || _loopSubject.value == AppLoopMode.all) {
      unawaited(preload(list[next % list.length]).catchError((Object _) {}));
    }
  }

  Future<void> _handleTrackCompleted() async {
    if (_sleepTimerSubject.value.stopAfterCurrentTrack) {
      cancelSleepTimer();
      await pause();
      await seek(Duration.zero);
      return;
    }

    final mode = _loopSubject.value;
    if (mode == AppLoopMode.one) {
      await seek(Duration.zero);
      await play();
      return;
    }

    await skipToNext(fromAutoComplete: true);
  }

  @override
  Future<void> play() async {
    switch (_loadState.value) {
      case TrackLoadState.loading:
      case TrackLoadState.switching:
        return;
      case TrackLoadState.ready:
        await _startPlaying(_playRequest);
      case TrackLoadState.idle:
      case TrackLoadState.unavailable:
      case TrackLoadState.failed:
        await _playAtIndex(currentIndex);
    }
  }

  @override
  Future<void> pause() async {
    if (_loadState.value == TrackLoadState.loading ||
        _loadState.value == TrackLoadState.switching) {
      final request = ++_playRequest;
      _cancelSources();
      _switchPosition.add(null);
      _loadState.add(TrackLoadState.idle);
      await _runNative(request, _player.stop);
      return;
    }
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    final request = ++_playRequest;
    _cancelSources();
    _switchPosition.add(null);
    _loadedAudio = null;
    _loadState.add(TrackLoadState.idle);
    await _runNative(request, _player.stop);
    if (request == _playRequest) await super.stop();
  }

  Future<void> dismissPlayer() async {
    _currentIndexSubject.add(-1);
    mediaItem.add(null);
    _loadFailure.add(null);
    _activeDuration.add(null);
    _updateAnchor(Duration.zero);
    cancelSleepTimer();
    playbackState.add(PlaybackState());
    await stop();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_loadState.value == TrackLoadState.ready) {
      _updateAnchor(position);
      await _player.seek(position);
      _updateAnchor(_player.position);
    }
  }

  @override
  Future<void> skipToNext({bool fromAutoComplete = false}) async {
    final list = currentQueue;
    if (list.isEmpty) return;

    if (_shuffleSubject.value && list.length > 1) {
      final rand = Random();
      int nextIdx = currentIndex;
      while (nextIdx == currentIndex) {
        nextIdx = rand.nextInt(list.length);
      }
      await _playAtIndex(nextIdx);
      return;
    }

    final nextIndex = currentIndex + 1;
    if (nextIndex < list.length) {
      await _playAtIndex(nextIndex);
    } else if (_loopSubject.value == AppLoopMode.all || !fromAutoComplete) {
      await _playAtIndex(0);
    } else {
      await pause();
      await seek(Duration.zero);
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_loadState.value == TrackLoadState.ready &&
        _player.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    final list = currentQueue;
    if (list.isEmpty) return;
    final prevIndex = currentIndex - 1;
    if (prevIndex >= 0) {
      await _playAtIndex(prevIndex);
    } else {
      await _playAtIndex(list.length - 1);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) => _playAtIndex(index);

  void toggleShuffle() {
    _shuffleSubject.add(!_shuffleSubject.value);
    _preloadNext();
  }

  void cycleLoopMode() {
    final next = switch (_loopSubject.value) {
      AppLoopMode.off => AppLoopMode.all,
      AppLoopMode.all => AppLoopMode.one,
      AppLoopMode.one => AppLoopMode.off,
    };
    _loopSubject.add(next);
    _preloadNext();
  }

  @override
  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.75, 1.5);
    _anchorPosition = _interpolatedPosition();
    _anchorWallClock = DateTime.now();
    _speedSubject.add(clamped);
    await _player.setSpeed(clamped);
  }

  void setSleepTimer(Duration duration) {
    _sleepTimer?.cancel();
    var remaining = duration;
    _sleepTimerSubject.add(SleepTimerState(remaining: remaining));

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      remaining -= const Duration(seconds: 1);
      if (remaining <= Duration.zero) {
        timer.cancel();
        _sleepTimerSubject.add(const SleepTimerState());
        await pause();
      } else {
        _sleepTimerSubject.add(SleepTimerState(remaining: remaining));
      }
    });
  }

  void setSleepAfterCurrentTrack() {
    _sleepTimer?.cancel();
    _sleepTimerSubject.add(const SleepTimerState(stopAfterCurrentTrack: true));
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTimerSubject.add(const SleepTimerState());
  }

  MediaItem _toMediaItem(Track track) {
    return MediaItem(
      id: track.id,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: track.duration > Duration.zero ? track.duration : null,
      artUri: track.coverUrl.isEmpty ? null : Uri.tryParse(track.coverUrl),
    );
  }

  Future<void> disposeHandler() async {
    ++_playRequest;
    _sleepTimer?.cancel();
    _positionTicker?.cancel();
    _cancelSources();
    await _nativeOperation;
    await _playbackEvents.cancel();
    await _positionSub?.cancel();
    await _playingSub?.cancel();
    await _processingSub?.cancel();
    await _durationSub?.cancel();
    await _activeDurationSub?.cancel();
    await _switchPosSub?.cancel();
    await _player.dispose();
    await _queueTracksSubject.close();
    await _currentIndexSubject.close();
    await _shuffleSubject.close();
    await _loopSubject.close();
    await _speedSubject.close();
    await _sleepTimerSubject.close();
    await _loadState.close();
    await _loadFailure.close();
    await _switchPosition.close();
    await _activeDuration.close();
    await _smoothPositionSubject.close();
  }
}

Future<AppAudioHandler> initAppAudioHandler() async {
  if (kIsWeb) return AppAudioHandler();
  try {
    return await AudioService.init(
      builder: () => AppAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.soundwave.music.channel.audio',
        androidNotificationChannelName: 'SoundWave Music Playback',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  } catch (_) {
    // Fallback khi nền tảng không hỗ trợ AudioService.
    return AppAudioHandler();
  }
}
