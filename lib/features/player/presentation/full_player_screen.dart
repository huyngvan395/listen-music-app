import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;

import '../../../core/audio/app_audio_handler.dart';
import '../../../core/audio/player_providers.dart';
import '../../../core/models/track.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/dynamic_palette_provider.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/mix_chapter_parser.dart';
import '../../../core/widgets/glass_container.dart';
import 'mix_tracklist_panel.dart';
import 'player_lyrics_sheet.dart';

class FullPlayerScreen extends ConsumerStatefulWidget {
  const FullPlayerScreen({super.key});

  @override
  ConsumerState<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends ConsumerState<FullPlayerScreen> {
  bool _showDesktopLyrics = true;

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(currentTrackProvider).valueOrNull;
    if (track == null) {
      return Scaffold(
        backgroundColor: AppTheme.background,
        appBar: AppBar(leading: BackButton(onPressed: () => _close(context))),
        body: const Center(child: Text('Chưa có bài hát nào đang phát')),
      );
    }

    final palette =
        ref.watch(dynamicPaletteProvider).valueOrNull ??
        DynamicPaletteColors.fallback;
    final isPlaying = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final load =
        ref.watch(trackLoadProvider).valueOrNull ?? TrackLoadState.idle;
    final loadFailure = ref.watch(trackLoadFailureProvider).valueOrNull;
    final currentPosition = ref.watch(positionDataProvider).valueOrNull;
    final processing = ref.watch(processingStateProvider).valueOrNull;
    final showPreparing =
        load == TrackLoadState.loading &&
        processing == ProcessingState.loading &&
        (currentPosition?.position ?? Duration.zero) == Duration.zero;
    final switching = load == TrackLoadState.switching;
    final canSeek = load == TrackLoadState.ready;
    final posData =
        ((canSeek || switching) ? currentPosition : null) ??
        PositionData(
          position: Duration.zero,
          bufferedPosition: Duration.zero,
          duration: track.duration,
        );
    final shuffle = ref.watch(shuffleEnabledProvider).valueOrNull ?? false;
    final loopMode = ref.watch(loopModeProvider).valueOrNull ?? AppLoopMode.off;
    final speed = ref.watch(playbackSpeedProvider).valueOrNull ?? 1.0;
    final sleepTimer =
        ref.watch(sleepTimerProvider).valueOrNull ?? const SleepTimerState();
    final isFavorite = ref.watch(favoritesProvider).contains(track.id);
    final mix = ref.watch(currentTrackMixProvider);
    final chapterIndex = currentChapterIndexAt(mix.chapters, posData.position);
    final chapter = chapterIndex < 0 ? null : mix.chapters[chapterIndex];
    final durationMs = posData.duration.isNegative
        ? 0
        : posData.duration.inMilliseconds;

    final playerPadding = ((MediaQuery.sizeOf(context).width - 772) / 2).clamp(
      24.0,
      double.infinity,
    );

    final isWideScreen = MediaQuery.sizeOf(context).width >= 900;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [palette.backgroundTop, palette.backgroundBottom],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
            onPressed: () => _close(context),
          ),
          centerTitle: true,
          title: Column(
            children: [
              Text(
                'ĐANG PHÁT TỪ',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.2,
                  color: Colors.white.withValues(alpha: 0.65),
                ),
              ),
              Text(
                track.source,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: Icon(
                mix.isMix ? Icons.queue_music_rounded : Icons.lyrics_rounded,
                color: isWideScreen && _showDesktopLyrics
                    ? palette.primary
                    : null,
              ),
              tooltip: isWideScreen
                  ? (_showDesktopLyrics ? 'Ẩn cột lời' : 'Hiện cột lời')
                  : (mix.isMix ? mixTracklistTitle : 'Xem lời bài hát'),
              onPressed: () {
                if (isWideScreen) {
                  setState(() => _showDesktopLyrics = !_showDesktopLyrics);
                } else {
                  _showLyricsSheet(context);
                }
              },
            ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 900;
              final playerControls = _buildPlayerColumn(
                context: context,
                track: track,
                palette: palette,
                isPlaying: isPlaying,
                load: load,
                loadFailureDetail: loadFailure?.detail,
                showPreparing: showPreparing,
                switching: switching,
                canSeek: canSeek,
                posData: posData,
                shuffle: shuffle,
                loopMode: loopMode,
                speed: speed,
                sleepTimer: sleepTimer,
                isFavorite: isFavorite,
                mix: mix,
                chapterIndex: chapterIndex,
                chapter: chapter,
                durationMs: durationMs,
                isWide: isWide,
              );

              if (!isWide) {
                return Padding(
                  padding: EdgeInsets.symmetric(horizontal: playerPadding),
                  child: playerControls,
                );
              }

              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(32, 8, 32, 20),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 44,
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 480),
                              child: playerControls,
                            ),
                          ),
                        ),
                        if (_showDesktopLyrics) ...[
                          const SizedBox(width: 32),
                          Expanded(
                            flex: 56,
                            child: GlassContainer(
                              borderRadius: BorderRadius.circular(24),
                              tintColor: Colors.black,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.1),
                              ),
                              child: const PlayerLyricsOrChaptersPanel(
                                showHeading: false,
                                embeddedDesktop: true,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPlayerColumn({
    required BuildContext context,
    required Track track,
    required DynamicPaletteColors palette,
    required bool isPlaying,
    required TrackLoadState load,
    required String? loadFailureDetail,
    required bool showPreparing,
    required bool switching,
    required bool canSeek,
    required PositionData posData,
    required bool shuffle,
    required AppLoopMode loopMode,
    required double speed,
    required SleepTimerState sleepTimer,
    required bool isFavorite,
    required MixTrackData mix,
    required int chapterIndex,
    required MixChapter? chapter,
    required int durationMs,
    required bool isWide,
  }) {
    return Column(
      children: [
        const SizedBox(height: 8),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isWide ? 360 : double.infinity,
              maxHeight: isWide ? 360 : double.infinity,
            ),
            child: _buildArtworkView(track, palette),
          ),
        ),
        const SizedBox(height: 16),
        // Tiêu đề, nghệ sĩ & nút yêu thích
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                  ),
                  if (chapter != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: InkWell(
                        onTap: isWide ? null : () => _showLyricsSheet(context),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          child: Text(
                            'Đang phát khúc ${chapterIndex + 1}/${mix.chapters.length} • ${chapter.title}',
                            key: ValueKey((track.id, chapter.startTime)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: palette.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(
                isFavorite ? Icons.favorite : Icons.favorite_border,
                color: isFavorite ? AppTheme.accentPink : Colors.white,
                size: 28,
              ),
              onPressed: () =>
                  ref.read(favoritesProvider.notifier).toggle(track),
            ),
          ],
        ),
        if ((showPreparing ? 'Đang chuẩn bị phát…' : load.message)
            case final message?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        if ((load == TrackLoadState.failed ||
                load == TrackLoadState.unavailable) &&
            loadFailureDetail != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Lỗi: $loadFailureDetail',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        const SizedBox(height: 8),
        // Thanh tua thời gian
        Slider(
          value: posData.position.inMilliseconds
              .clamp(0, durationMs)
              .toDouble(),
          max: durationMs > 0 ? durationMs.toDouble() : 1.0,
          activeColor: palette.primary,
          semanticFormatterCallback: (value) =>
              formatDuration(Duration(milliseconds: value.round())),
          onChanged: !canSeek || durationMs == 0
              ? null
              : (value) {
                  ref
                      .read(audioHandlerProvider)
                      .seek(Duration(milliseconds: value.round()));
                },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(posData.position),
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              Text(
                formatDuration(posData.duration),
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Điều khiển chính: Shuffle, Prev, Play/Pause, Next, Loop
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              icon: Icon(
                Icons.shuffle_rounded,
                color: shuffle ? palette.primary : Colors.white60,
              ),
              onPressed: () => ref.read(audioHandlerProvider).toggleShuffle(),
            ),
            IconButton(
              icon: const Icon(Icons.skip_previous_rounded, size: 38),
              onPressed: () =>
                  ref.read(audioHandlerProvider).skipToPrevious(),
            ),
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: palette.primary.withValues(alpha: 0.45),
                    blurRadius: 18,
                  ),
                ],
              ),
              child: IconButton(
                iconSize: 42,
                color: Colors.black,
                tooltip: isPlaying ? 'Tạm dừng' : 'Phát',
                icon: showPreparing
                    ? const SizedBox.square(
                        dimension: 26,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black,
                        ),
                      )
                    : Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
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
            ),
            IconButton(
              icon: const Icon(Icons.skip_next_rounded, size: 38),
              onPressed: () => ref.read(audioHandlerProvider).skipToNext(),
            ),
            IconButton(
              icon: Icon(
                loopMode == AppLoopMode.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                color: loopMode == AppLoopMode.off
                    ? Colors.white60
                    : palette.primary,
              ),
              onPressed: () => ref.read(audioHandlerProvider).cycleLoopMode(),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Thanh công cụ phụ: Tốc độ phát, Hẹn giờ tắt nhạc, Hàng đợi phát
        GlassContainer(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          borderRadius: BorderRadius.circular(14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              TextButton.icon(
                onPressed: () => _showSpeedDialog(context, ref, speed),
                icon: const Icon(Icons.speed, size: 18),
                label: Text('${speed}x'),
              ),
              TextButton.icon(
                onPressed: () =>
                    _showSleepTimerSheet(context, ref, sleepTimer),
                icon: Icon(
                  Icons.bedtime_outlined,
                  size: 18,
                  color: sleepTimer.isActive ? palette.primary : null,
                ),
                label: Text(
                  sleepTimer.stopAfterCurrentTrack
                      ? 'Hết bài'
                      : (sleepTimer.remaining != null
                            ? formatDuration(sleepTimer.remaining!)
                            : 'Hẹn giờ'),
                ),
              ),
              TextButton.icon(
                onPressed: () => _showQueueSheet(context),
                icon: const Icon(Icons.queue_music, size: 18),
                label: const Text('Hàng đợi'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  void _close(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  Widget _buildArtworkView(Track track, DynamicPaletteColors palette) {
    return Center(
      child: AspectRatio(
        aspectRatio: 1,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            boxShadow: [
              BoxShadow(
                color: palette.primary.withValues(alpha: 0.35),
                blurRadius: 36,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: CachedNetworkImage(
              imageUrl: track.coverUrl,
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }

  void _showLyricsSheet(BuildContext context) {
    if (kIsWeb) {
      context.push('/lyrics');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppTheme.surface,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: const PlayerLyricsSheet(),
      ),
    );
  }

  void _showSpeedDialog(
    BuildContext context,
    WidgetRef ref,
    double currentSpeed,
  ) {
    const speeds = [0.75, 1.0, 1.25, 1.5];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Tốc độ phát',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                children: speeds.map((s) {
                  final selected = (currentSpeed - s).abs() < 0.01;
                  return ChoiceChip(
                    label: Text('${s}x'),
                    selected: selected,
                    onSelected: (_) {
                      ref.read(audioHandlerProvider).setSpeed(s);
                      Navigator.pop(ctx);
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSleepTimerSheet(
    BuildContext context,
    WidgetRef ref,
    SleepTimerState state,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Hẹn giờ tắt nhạc',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text('15 phút'),
              onTap: () {
                ref
                    .read(audioHandlerProvider)
                    .setSleepTimer(const Duration(minutes: 15));
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text('30 phút'),
              onTap: () {
                ref
                    .read(audioHandlerProvider)
                    .setSleepTimer(const Duration(minutes: 30));
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text('60 phút'),
              onTap: () {
                ref
                    .read(audioHandlerProvider)
                    .setSleepTimer(const Duration(minutes: 60));
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.music_off_outlined),
              title: const Text('Sau khi hết bài hiện tại'),
              onTap: () {
                ref.read(audioHandlerProvider).setSleepAfterCurrentTrack();
                Navigator.pop(ctx);
              },
            ),
            if (state.isActive)
              ListTile(
                leading: const Icon(
                  Icons.cancel_outlined,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Hủy hẹn giờ',
                  style: TextStyle(color: Colors.redAccent),
                ),
                onTap: () {
                  ref.read(audioHandlerProvider).cancelSleepTimer();
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showQueueSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => Consumer(
        builder: (context, ref, _) {
          final queue = ref.watch(queueTracksProvider).valueOrNull ?? [];
          final current = ref.watch(currentTrackProvider).valueOrNull;

          return DraggableScrollableSheet(
            initialChildSize: 0.65,
            maxChildSize: 0.9,
            minChildSize: 0.4,
            expand: false,
            builder: (_, _) => Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Danh sách chờ phát (Kéo để sắp xếp)',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    itemCount: queue.length,
                    onReorder: (oldIndex, newIndex) {
                      ref
                          .read(audioHandlerProvider)
                          .reorderQueue(oldIndex, newIndex);
                    },
                    itemBuilder: (context, index) {
                      final item = queue[index];
                      final isCurrent = item.id == current?.id;
                      return ListTile(
                        key: ValueKey(item.id),
                        onTap: () => ref
                            .read(audioHandlerProvider)
                            .skipToQueueItem(index),
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: CachedNetworkImage(
                            imageUrl: item.coverUrl,
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                          ),
                        ),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isCurrent
                                ? AppTheme.secondary
                                : Colors.white,
                          ),
                        ),
                        subtitle: Text(
                          item.duration > Duration.zero
                              ? '${item.artist} • ${formatDuration(item.duration)}'
                              : item.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () => ref
                                  .read(audioHandlerProvider)
                                  .removeTrackAt(index),
                            ),
                            const Icon(Icons.drag_handle),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
