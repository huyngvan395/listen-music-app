import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;

import '../../../core/audio/app_audio_handler.dart';
import '../../../core/audio/player_providers.dart';
import '../../../core/theme/dynamic_palette_provider.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/widgets/glass_container.dart';
import 'full_player_screen.dart';

class MiniPlayerWidget extends ConsumerWidget {
  const MiniPlayerWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider).valueOrNull;
    if (track == null) return const SizedBox.shrink();

    final isPlaying = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final load =
        ref.watch(trackLoadProvider).valueOrNull ?? TrackLoadState.idle;
    final posData = ref.watch(positionDataProvider).valueOrNull;
    final processing = ref.watch(processingStateProvider).valueOrNull;
    final switching = load == TrackLoadState.switching;
    final showPreparing =
        load == TrackLoadState.loading &&
        processing == ProcessingState.loading &&
        (posData?.position ?? Duration.zero) == Duration.zero;
    final palette =
        ref.watch(dynamicPaletteProvider).valueOrNull ??
        DynamicPaletteColors.fallback;

    final hasProgress =
        (load == TrackLoadState.ready || switching) &&
        posData != null &&
        posData.duration > Duration.zero;
    final progress = hasProgress
        ? (posData.position.inMilliseconds / posData.duration.inMilliseconds)
              .clamp(0.0, 1.0)
        : 0.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: GestureDetector(
        onTap: () => openFullPlayer(context),
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -200) {
            openFullPlayer(context);
          }
        },
        child: GlassContainer(
          tintColor: palette.secondary,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: palette.primary.withValues(alpha: 0.35),
            width: 1,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: CachedNetworkImage(
                        imageUrl: track.coverUrl,
                        width: 44,
                        height: 44,
                        fit: BoxFit.cover,
                        errorWidget: (_, _, _) => const SizedBox.square(
                          dimension: 44,
                          child: Icon(Icons.music_note_rounded),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            showPreparing
                                ? 'Đang chuẩn bị phát…'
                                : load.message ?? track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: isPlaying ? 'Tạm dừng' : 'Phát',
                      icon: Icon(
                        isPlaying
                            ? Icons.pause_circle_filled
                            : Icons.play_circle_filled,
                        color: Colors.white,
                        size: 34,
                      ),
                      onPressed: load == TrackLoadState.loading || switching
                          ? null
                          : () {
                              final handler = ref.read(audioHandlerProvider);
                              if (isPlaying) {
                                handler.pause();
                              } else {
                                handler.play();
                              }
                            },
                    ),
                    IconButton(
                      tooltip: 'Bài tiếp theo',
                      icon: const Icon(
                        Icons.skip_next_rounded,
                        color: Colors.white,
                        size: 26,
                      ),
                      onPressed: () =>
                          ref.read(audioHandlerProvider).skipToNext(),
                    ),
                    IconButton(
                      tooltip: 'Đóng trình phát',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 44,
                      ),
                      icon: const Icon(Icons.close_rounded, size: 22),
                      onPressed: () =>
                          ref.read(audioHandlerProvider).dismissPlayer(),
                    ),
                  ],
                ),
              ),
              ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(16),
                ),
                child: LinearProgressIndicator(
                  value: showPreparing ? null : progress,
                  semanticsValue: hasProgress
                      ? '${formatDuration(posData.position)} / ${formatDuration(posData.duration)}'
                      : null,
                  minHeight: 2.5,
                  backgroundColor: Colors.white.withValues(alpha: 0.12),
                  valueColor: AlwaysStoppedAnimation<Color>(palette.primary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static void openFullPlayer(BuildContext context) {
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 340),
        reverseTransitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, _, _) => const FullPlayerScreen(),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          );
        },
      ),
    );
  }
}
