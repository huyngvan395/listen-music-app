import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';

import '../models/resolved_audio.dart';
import '../models/track.dart';

enum AppLoopMode { off, all, one }

enum TrackLoadState {
  idle,
  loading,
  ready,
  unavailable,
  failed;

  String? get message => switch (this) {
    loading => 'Đang chuẩn bị phát…',
    unavailable => 'Bài hát tạm thời chưa có nguồn phát.',
    failed => 'Không phát được. Chạm để thử lại.',
    _ => null,
  };
}

typedef PlaybackEdition = ({bool isFullTrack, bool isUpgrading});

typedef AudioLookup =
    Future<ResolvedAudio?> Function(
      Track track, {
      required bool fullOnly,
      Uri? rejectedUrl,
    });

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
  static const _previewLength = Duration(seconds: 30);
  static const _fullBudget = Duration(seconds: 6);
  static const _loadBudget = Duration(seconds: 6);
  final _edition = BehaviorSubject<PlaybackEdition?>.seeded(null);
  ResolvedAudio? _loadedAudio;
  Uri? _rejectedFullUrl;
  Duration? _loadedDuration;
  int _playRequest = 0;
  Timer? _sleepTimer;
  void Function(Track track)? onTrackStarted;
  AudioLookup? resolveAudio;
  Future<Uri?> Function(Track track)? findPreview;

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
  Stream<TrackLoadState> get trackLoadStream => _loadState.stream;
  Stream<PlaybackEdition?> get playbackEditionStream => _edition.stream;
  Stream<bool> get shuffleStream => _shuffleSubject.stream;
  Stream<AppLoopMode> get loopModeStream => _loopSubject.stream;
  Stream<double> get speedStream => _speedSubject.stream;
  Stream<SleepTimerState> get sleepTimerStream => _sleepTimerSubject.stream;

  Stream<PositionData> get positionDataStream => Rx.combineLatest4(
    _player.positionStream,
    _player.bufferedPositionStream,
    _player.durationStream,
    _edition.stream,
    (Duration pos, Duration buf, Duration? dur, PlaybackEdition? _) =>
        PositionData(
          position: pos,
          bufferedPosition: buf,
          duration:
              dur ?? _loadedDuration ?? currentTrack?.duration ?? Duration.zero,
        ),
  );

  List<Track> get currentQueue => _queueTracksSubject.value;
  int get currentIndex => _currentIndexSubject.value;
  Track? get currentTrack {
    final list = currentQueue;
    final idx = currentIndex;
    if (idx >= 0 && idx < list.length) return list[idx];
    return null;
  }

  Future<void> _configureAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _listenToPlayer() {
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
    _player.errorStream.listen((_) {
      unawaited(_recoverPlayback(_playRequest));
    });

    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed &&
          _loadState.value == TrackLoadState.ready) {
        _handleTrackCompleted();
      }
    });
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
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
  }

  Future<void> _playAtIndex(int index) async {
    final list = currentQueue;
    if (index < 0 || index >= list.length) return;

    final request = ++_playRequest;
    final track = list[index];
    _loadedAudio = null;
    _loadedDuration = null;
    _rejectedFullUrl = null;
    _edition.add(null);
    _loadState.add(TrackLoadState.loading);
    _currentIndexSubject.add(index);
    mediaItem.add(_toMediaItem(track));

    try {
      final elapsed = Stopwatch()..start();
      await _player.stop().timeout(
        const Duration(milliseconds: 500),
        onTimeout: () {},
      );
      if (request != _playRequest) return;

      final pendingPreview = track.needsFullAudio ? _preview(track) : null;
      var audio = await _resolve(
        track,
        fullOnly: false,
        budget: _fullBudget - elapsed.elapsed,
      );
      if (request != _playRequest) return;
      if (audio != null &&
          await _load(
            track,
            audio,
            request,
            budget: audio.isFullTrack
                ? _fullBudget - elapsed.elapsed
                : _loadBudget,
          )) {
        onTrackStarted?.call(
          audio.isFullTrack
              ? track
              : track.copyWith(previewUrl: audio.url.toString()),
        );
        return;
      }
      if (request != _playRequest) return;

      if (audio?.isFullTrack ?? false) {
        _rejectedFullUrl = audio!.url;
      }
      if (!track.needsFullAudio && audio?.isFullTrack == true) {
        final alternate = await _resolve(
          track,
          fullOnly: true,
          budget: _fullBudget - elapsed.elapsed,
        );
        if (request != _playRequest) return;
        if (alternate != null &&
            await _load(
              track,
              alternate,
              request,
              budget: _fullBudget - elapsed.elapsed,
            )) {
          onTrackStarted?.call(track);
          return;
        }
        if (request != _playRequest) return;
        audio = alternate ?? audio;
      }
      final preview = track.previewUri == null
          ? await (pendingPreview ?? _preview(track)).timeout(
              _fullBudget - elapsed.elapsed,
              onTimeout: () => null,
            )
          : await _preview(track);
      if (request != _playRequest) return;
      if (preview != null &&
          (audio?.isFullTrack != false || preview.url != audio?.url) &&
          await _load(track, preview, request)) {
        onTrackStarted?.call(
          track.copyWith(previewUrl: preview.url.toString()),
        );
        return;
      }
      if (request == _playRequest) {
        _loadState.add(
          preview == null && audio == null
              ? TrackLoadState.unavailable
              : TrackLoadState.failed,
        );
      }
    } catch (_) {
      if (request == _playRequest) _loadState.add(TrackLoadState.failed);
    }
  }

  Future<ResolvedAudio?> _resolve(
    Track track, {
    required bool fullOnly,
    required Duration budget,
  }) async {
    if (budget <= Duration.zero) return null;
    try {
      final lookup = resolveAudio;
      if (lookup != null) {
        return await lookup(
              track,
              fullOnly: fullOnly,
              rejectedUrl: _rejectedFullUrl,
            )
            .then<ResolvedAudio?>((value) => value)
            .timeout(budget, onTimeout: () => null);
      }
      final direct = Track.audioUri(track.audioUrl);
      return !track.needsFullAudio &&
              direct != null &&
              direct != _rejectedFullUrl
          ? ResolvedAudio(url: direct, isFullTrack: true)
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<ResolvedAudio?> _preview(Track track) async {
    try {
      final url =
          track.previewUri ??
          await findPreview
              ?.call(track)
              .then<Uri?>((value) => value)
              .timeout(_loadBudget, onTimeout: () => null);
      return url == null ? null : ResolvedAudio(url: url, isFullTrack: false);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _load(
    Track track,
    ResolvedAudio audio,
    int request, {
    Duration budget = _loadBudget,
    Duration position = Duration.zero,
    bool autoPlay = true,
  }) async {
    if (request != _playRequest || budget <= Duration.zero) return false;
    try {
      final uriSource = AudioSource.uri(audio.url);
      final source = audio.isFullTrack
          ? uriSource
          : ClippingAudioSource(child: uriSource, end: _previewLength);
      final duration = await _player
          .setAudioSource(source, initialPosition: position)
          .timeout(budget);
      if (request != _playRequest) return false;
      if (audio.isFullTrack &&
          duration != null &&
          duration.inSeconds <= 35 &&
          (track.duration.inSeconds > 45 ||
              (track.needsFullAudio && track.duration == Duration.zero))) {
        return false;
      }
      await _player.setSpeed(_speedSubject.value);
      if (request != _playRequest) return false;

      _loadedAudio = audio;
      _loadedDuration =
          duration ?? (audio.isFullTrack ? track.duration : _previewLength);
      mediaItem.add(_toMediaItem(track.copyWith(duration: _loadedDuration)));
      _edition.add((isFullTrack: audio.isFullTrack, isUpgrading: false));
      _loadState.add(TrackLoadState.ready);
      if (autoPlay) unawaited(_startPlaying(request));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> tryFullAudio() async {
    final track = currentTrack;
    final preview = _loadedAudio;
    if (track == null ||
        preview == null ||
        preview.isFullTrack ||
        _loadState.value != TrackLoadState.ready ||
        _edition.value?.isUpgrading == true) {
      return false;
    }

    final request = _playRequest;
    _edition.add((isFullTrack: false, isUpgrading: true));
    final full = await _resolve(track, fullOnly: true, budget: _fullBudget);
    if (request != _playRequest || _loadState.value != TrackLoadState.ready) {
      return false;
    }
    if (full == null || !full.isFullTrack) {
      _edition.add((isFullTrack: false, isUpgrading: false));
      return false;
    }

    final position = _player.position;
    final wasPlaying = _player.playing;
    _loadState.add(TrackLoadState.loading);
    // Giữ bản nghe thử chạy trong lúc tìm. Chỉ đổi nguồn khi đã có URL mới.
    try {
      await _player.pause();
    } catch (_) {
      if (request == _playRequest) {
        _loadState.add(TrackLoadState.ready);
        _edition.add((isFullTrack: false, isUpgrading: false));
      }
      return false;
    }
    if (request != _playRequest) return false;
    if (await _load(
      track,
      full,
      request,
      position: position,
      autoPlay: wasPlaying,
    )) {
      return true;
    }
    if (request != _playRequest) return false;
    _rejectedFullUrl = full.url;
    if (!await _load(
          track,
          preview,
          request,
          position: position,
          autoPlay: wasPlaying,
        ) &&
        request == _playRequest) {
      _edition.add(null);
      _loadState.add(TrackLoadState.failed);
    }
    return false;
  }

  Future<void> _startPlaying(int request) async {
    try {
      await _player.play();
    } catch (_) {
      await _recoverPlayback(request);
    }
  }

  Future<void> _recoverPlayback(int request) async {
    if (request != _playRequest || _loadState.value != TrackLoadState.ready) {
      return;
    }
    final track = currentTrack;
    final audio = _loadedAudio;
    _loadState.add(TrackLoadState.loading);
    try {
      await _player.pause();
      if (request != _playRequest) return;
      if (track != null && audio?.isFullTrack == true) {
        _rejectedFullUrl = audio!.url;
        final preview = await _preview(track);
        if (preview != null && await _load(track, preview, request)) return;
      }
    } catch (_) {
      // Chuyển sang trạng thái có thể thử lại nếu trình phát đã ngắt kết nối.
    } finally {
      if (request == _playRequest &&
          _loadState.value == TrackLoadState.loading) {
        _edition.add(null);
        _loadState.add(TrackLoadState.failed);
      }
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
    if (_loadState.value == TrackLoadState.loading) {
      ++_playRequest;
      _edition.add(null);
      _loadState.add(TrackLoadState.idle);
      await _player.stop();
      return;
    }
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    ++_playRequest;
    _edition.add(null);
    _loadState.add(TrackLoadState.idle);
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_loadState.value == TrackLoadState.ready) await _player.seek(position);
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
  }

  void cycleLoopMode() {
    final next = switch (_loopSubject.value) {
      AppLoopMode.off => AppLoopMode.all,
      AppLoopMode.all => AppLoopMode.one,
      AppLoopMode.one => AppLoopMode.off,
    };
    _loopSubject.add(next);
  }

  @override
  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.75, 1.5);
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
    await _player.dispose();
    await _queueTracksSubject.close();
    await _currentIndexSubject.close();
    await _shuffleSubject.close();
    await _loopSubject.close();
    await _speedSubject.close();
    await _sleepTimerSubject.close();
    await _loadState.close();
    await _edition.close();
  }
}

Future<AppAudioHandler> initAppAudioHandler() async {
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
    // Fallback trên nền tảng desktop/web nếu AudioService không khả dụng
    return AppAudioHandler();
  }
}
