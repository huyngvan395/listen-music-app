import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/app_audio_handler.dart';
import '../../../core/audio/player_providers.dart';
import '../../../core/utils/duration_formatter.dart';

/// Thanh tiến trình phát nhạc độc lập: chỉ rebuild khi `smoothPositionProvider`
/// cập nhật (100ms/lần) và giữ vị trí kéo mượt mà không bị giật ngược khi `seek`.
class PlayerProgressBar extends ConsumerStatefulWidget {
  final Color accentColor;
  final Duration fallbackDuration;

  const PlayerProgressBar({
    super.key,
    required this.accentColor,
    required this.fallbackDuration,
  });

  @override
  ConsumerState<PlayerProgressBar> createState() => _PlayerProgressBarState();
}

class _PlayerProgressBarState extends ConsumerState<PlayerProgressBar> {
  Duration? _draggingPosition;
  Duration? _pendingSeekTarget;

  @override
  Widget build(BuildContext context) {
    final load =
        ref.watch(trackLoadProvider).valueOrNull ?? TrackLoadState.idle;
    final canSeek = load == TrackLoadState.ready;
    final switching = load == TrackLoadState.switching;
    final currentPos = ref.watch(smoothPositionProvider).valueOrNull;

    final posData =
        ((canSeek || switching) ? currentPos : null) ??
        PositionData(
          position: Duration.zero,
          bufferedPosition: Duration.zero,
          duration: widget.fallbackDuration,
        );

    final durationMs = posData.duration.isNegative
        ? 0
        : posData.duration.inMilliseconds;

    // Giữ vị trí kéo cho tới khi seek() hoàn tất hoặc luồng phát đã tới gần đích
    if (_pendingSeekTarget != null &&
        (posData.position - _pendingSeekTarget!).abs() <=
            const Duration(milliseconds: 500)) {
      _pendingSeekTarget = null;
    }

    final displayPosition =
        _draggingPosition ?? _pendingSeekTarget ?? posData.position;
    final sliderValue = displayPosition.inMilliseconds
        .clamp(0, durationMs)
        .toDouble();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Slider(
          value: sliderValue,
          max: durationMs > 0 ? durationMs.toDouble() : 1.0,
          activeColor: widget.accentColor,
          semanticFormatterCallback: (value) =>
              formatDuration(Duration(milliseconds: value.round())),
          onChangeStart: !canSeek || durationMs == 0
              ? null
              : (value) {
                  setState(() {
                    _draggingPosition = Duration(milliseconds: value.round());
                    _pendingSeekTarget = null;
                  });
                },
          onChanged: !canSeek || durationMs == 0
              ? null
              : (value) {
                  setState(() {
                    _draggingPosition = Duration(milliseconds: value.round());
                  });
                },
          onChangeEnd: !canSeek || durationMs == 0
              ? null
              : (value) async {
                  final target = Duration(milliseconds: value.round());
                  setState(() {
                    _draggingPosition = null;
                    _pendingSeekTarget = target;
                  });
                  await ref.read(audioHandlerProvider).seek(target);
                  if (mounted) {
                    setState(() {
                      _pendingSeekTarget = null;
                    });
                  }
                },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(displayPosition),
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              Text(
                formatDuration(posData.duration),
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
