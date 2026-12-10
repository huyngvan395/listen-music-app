import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../data/curated_catalog.dart';
import '../models/ambient_sound.dart';

/// Bộ trộn âm thanh đa luồng (Ambient Sound Mixer) cho Lo-fi & Focus Zone.
/// Mỗi âm thanh môi trường sở hữu một `AudioPlayer` độc lập chạy song song với trình phát chính.
class AmbientMixerNotifier extends Notifier<List<AmbientSound>> {
  final Map<String, AudioPlayer> _players = {};

  @override
  List<AmbientSound> build() {
    ref.onDispose(() {
      for (final player in _players.values) {
        player.dispose();
      }
      _players.clear();
    });
    return CuratedCatalog.defaultAmbientSounds;
  }

  Future<AudioPlayer> _getOrCreatePlayer(AmbientSound sound) async {
    if (_players.containsKey(sound.id)) {
      return _players[sound.id]!;
    }
    final player = AudioPlayer();
    _players[sound.id] = player;
    try {
      await player.setAudioSource(AudioSource.uri(Uri.parse(sound.audioUrl)));
      await player.setLoopMode(LoopMode.one);
      await player.setVolume(sound.volume);
    } catch (_) {
      // Bỏ qua lỗi kết nối nếu thiết bị ngoại tuyến
    }
    return player;
  }

  Future<void> toggleSound(String id) async {
    final idx = state.indexWhere((s) => s.id == id);
    if (idx == -1) return;

    final target = state[idx];
    final nextPlaying = !target.isPlaying;

    state = [
      for (final s in state)
        if (s.id == id) s.copyWith(isPlaying: nextPlaying) else s,
    ];

    final player = await _getOrCreatePlayer(target);
    if (nextPlaying) {
      await player.setVolume(target.volume);
      await player.play();
    } else {
      await player.pause();
    }
  }

  Future<void> setVolume(String id, double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    state = [
      for (final s in state)
        if (s.id == id) s.copyWith(volume: clamped) else s,
    ];

    final player = _players[id];
    if (player != null) {
      await player.setVolume(clamped);
    }
  }

  Future<void> stopAll() async {
    state = [
      for (final s in state) s.copyWith(isPlaying: false),
    ];
    for (final player in _players.values) {
      await player.pause();
    }
  }
}

final ambientMixerProvider =
    NotifierProvider<AmbientMixerNotifier, List<AmbientSound>>(
  AmbientMixerNotifier.new,
);
