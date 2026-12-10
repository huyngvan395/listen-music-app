import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/ambient_mixer_service.dart';
import '../../../core/audio/player_providers.dart';
import '../../../core/models/ambient_sound.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/track_tile.dart';

class LofiStudioScreen extends ConsumerStatefulWidget {
  const LofiStudioScreen({super.key});

  @override
  ConsumerState<LofiStudioScreen> createState() => _LofiStudioScreenState();
}

class _LofiStudioScreenState extends ConsumerState<LofiStudioScreen> {
  static const List<String> _categories = [
    'Tất cả',
    'Lo-fi Chill',
    'Study Beats',
    'Coding Flow',
    'Night Rain',
    'Acoustic Cafe',
  ];

  String _selectedCategory = 'Tất cả';

  // Pomodoro State
  bool _isFocusPhase = true;
  bool _isTimerRunning = false;
  int _remainingSeconds = 25 * 60;
  Timer? _pomodoroTimer;

  @override
  void dispose() {
    _pomodoroTimer?.cancel();
    super.dispose();
  }

  void _toggleTimer() {
    if (_isTimerRunning) {
      _pomodoroTimer?.cancel();
      setState(() => _isTimerRunning = false);
    } else {
      setState(() => _isTimerRunning = true);
      _pomodoroTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (_remainingSeconds <= 1) {
          timer.cancel();
          setState(() {
            _isFocusPhase = !_isFocusPhase;
            _remainingSeconds = (_isFocusPhase ? 25 : 5) * 60;
            _isTimerRunning = false;
          });
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  _isFocusPhase
                      ? 'Hết giờ nghỉ! Bắt đầu phiên tập trung 25 phút.'
                      : 'Hoàn thành phiên tập trung! Hãy nghỉ ngơi 5 phút.',
                ),
              ),
            );
          }
        } else {
          setState(() => _remainingSeconds -= 1);
        }
      });
    }
  }

  void _switchPhase(bool focus) {
    _pomodoroTimer?.cancel();
    setState(() {
      _isFocusPhase = focus;
      _isTimerRunning = false;
      _remainingSeconds = (focus ? 25 : 5) * 60;
    });
  }

  String _formatClock(int totalSec) {
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  IconData _ambientIcon(String iconName) {
    return switch (iconName) {
      'rain' => Icons.water_drop_outlined,
      'cafe' => Icons.local_cafe_outlined,
      'fire' => Icons.local_fire_department_outlined,
      'noise' => Icons.waves_rounded,
      'vinyl' => Icons.album_outlined,
      _ => Icons.surround_sound_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ambientSounds = ref.watch(ambientMixerProvider);
    final catalogAsync = ref.watch(catalogProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Lo-fi & Focus Zone'),
        actions: [
          if (ambientSounds.any((s) => s.isPlaying))
            TextButton(
              onPressed: () =>
                  ref.read(ambientMixerProvider.notifier).stopAll(),
              child: const Text('Tắt tất cả'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 130),
        children: [
          // Pomodoro Timer Card
          GlassContainer(
            tintColor: _isFocusPhase ? AppTheme.primary : AppTheme.secondary,
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('Tập trung 25p'),
                      selected: _isFocusPhase,
                      onSelected: (_) => _switchPhase(true),
                    ),
                    const SizedBox(width: 10),
                    ChoiceChip(
                      label: const Text('Nghỉ ngơi 5p'),
                      selected: !_isFocusPhase,
                      onSelected: (_) => _switchPhase(false),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  _formatClock(_remainingSeconds),
                  style: const TextStyle(
                    fontSize: 48,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _toggleTimer,
                      icon: Icon(
                        _isTimerRunning ? Icons.pause : Icons.play_arrow,
                      ),
                      label: Text(_isTimerRunning ? 'Tạm dừng' : 'Bắt đầu'),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: () => _switchPhase(_isFocusPhase),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Đặt lại'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          // Ambient Sound Mixer
          const Text(
            'Ambient Sound Mixer (Trộn âm thanh nền)',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          const Text(
            'Chạy song song với trình phát nhạc chính để tạo không gian tập trung riêng.',
            style: TextStyle(fontSize: 12.5, color: Colors.white60),
          ),
          const SizedBox(height: 12),
          ...ambientSounds.map(
            (AmbientSound sound) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: GlassContainer(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: sound.isPlaying
                      ? AppTheme.secondary.withValues(alpha: 0.6)
                      : Colors.white.withValues(alpha: 0.1),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(
                          _ambientIcon(sound.iconName),
                          color: sound.isPlaying
                              ? AppTheme.secondary
                              : Colors.white60,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            sound.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14.5,
                            ),
                          ),
                        ),
                        Switch.adaptive(
                          value: sound.isPlaying,
                          onChanged: (_) => ref
                              .read(ambientMixerProvider.notifier)
                              .toggleSound(sound.id),
                        ),
                      ],
                    ),
                    Slider(
                      value: sound.volume,
                      onChanged: (v) => ref
                          .read(ambientMixerProvider.notifier)
                          .setVolume(sound.id, v),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Danh mục nhạc Lo-fi
          const Text(
            'Kênh nhạc Lo-fi & Focus',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _categories.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final cat = _categories[idx];
                return ChoiceChip(
                  label: Text(cat),
                  selected: _selectedCategory == cat,
                  onSelected: (_) => setState(() => _selectedCategory = cat),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          catalogAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text('Lỗi: $e'),
            data: (tracks) {
              final lofiTracks = tracks.where((t) {
                if (t.lofiCategory == null) return false;
                if (_selectedCategory == 'Tất cả') return true;
                return t.lofiCategory == _selectedCategory;
              }).toList();

              return Column(
                children: lofiTracks
                    .map(
                      (track) => TrackTile(
                        track: track,
                        onTap: () => ref
                            .read(audioHandlerProvider)
                            .setQueueAndPlay(
                              lofiTracks,
                              initialIndex: lofiTracks.indexOf(track),
                            ),
                      ),
                    )
                    .toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}
