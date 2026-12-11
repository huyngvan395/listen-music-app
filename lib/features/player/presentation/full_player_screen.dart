import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/app_audio_handler.dart';
import '../../../core/audio/player_providers.dart';
import '../../../core/models/lyric_line.dart';
import '../../../core/models/track.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/dynamic_palette_provider.dart';
import '../../../core/utils/lrc_parser.dart';
import '../../../core/widgets/glass_container.dart';
import 'share_lyric_card_sheet.dart';

class FullPlayerScreen extends ConsumerStatefulWidget {
  const FullPlayerScreen({super.key});

  @override
  ConsumerState<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends ConsumerState<FullPlayerScreen> {
  bool _showLyrics = false;
  final ScrollController _lyricsScrollController = ScrollController();
  int _lastActiveLyricIndex = -1;

  @override
  void dispose() {
    _lyricsScrollController.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  void _scrollToLyric(int index) {
    if (index == _lastActiveLyricIndex || index < 0) return;
    _lastActiveLyricIndex = index;
    if (_lyricsScrollController.hasClients) {
      final targetOffset = (index * 46.0 - 90).clamp(
        0.0,
        _lyricsScrollController.position.maxScrollExtent,
      );
      _lyricsScrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(currentTrackProvider).valueOrNull;
    if (track == null) {
      return Scaffold(
        backgroundColor: AppTheme.background,
        appBar: AppBar(),
        body: const Center(child: Text('Chưa có bài hát nào đang phát')),
      );
    }

    final palette =
        ref.watch(dynamicPaletteProvider).valueOrNull ??
        DynamicPaletteColors.fallback;
    final isPlaying = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final load =
        ref.watch(trackLoadProvider).valueOrNull ?? TrackLoadState.idle;
    final edition = ref.watch(playbackEditionProvider).valueOrNull;
    final currentPosition = ref.watch(positionDataProvider).valueOrNull;
    final canSeek = load == TrackLoadState.ready;
    final posData =
        (canSeek ? currentPosition : null) ??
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
    final fetchedLrc = ref.watch(currentTrackLyricsProvider(track)).valueOrNull;
    final lyrics = LrcParser.parse(fetchedLrc ?? track.lrcLyrics);

    final activeLyricIdx = LrcParser.activeIndexAt(lyrics, posData.position);
    if (_showLyrics && activeLyricIdx >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToLyric(activeLyricIdx);
      });
    }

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
            onPressed: () => Navigator.of(context).pop(),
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
                track.album,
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
                _showLyrics ? Icons.album_rounded : Icons.lyrics_rounded,
              ),
              tooltip: _showLyrics ? 'Xem ảnh bìa' : 'Xem lời bài hát',
              onPressed: () => setState(() => _showLyrics = !_showLyrics),
            ),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: _showLyrics
                        ? _buildLyricsView(lyrics, activeLyricIdx, palette)
                        : _buildArtworkView(track, palette),
                  ),
                ),
                const SizedBox(height: 18),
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
                        ],
                      ),
                    ),
                    if (lyrics.isNotEmpty)
                      IconButton(
                        icon: const Icon(
                          Icons.auto_awesome,
                          color: Colors.white70,
                        ),
                        tooltip: 'Chia sẻ Lyric Card',
                        onPressed: () {
                          showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => ShareLyricCardSheet(
                              track: track,
                              lyrics: lyrics,
                              palette: palette,
                            ),
                          );
                        },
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
                if (canSeek && edition != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: edition.isFullTrack
                                ? const Color(
                                    0xFF80E8A6,
                                  ).withValues(alpha: 0.16)
                                : Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            child: Text(
                              edition.isFullTrack
                                  ? 'Bản đầy đủ'
                                  : 'Bản nghe thử 30s',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: edition.isFullTrack
                                    ? const Color(0xFFA6F2BF)
                                    : Colors.white70,
                              ),
                            ),
                          ),
                        ),
                        if (!edition.isFullTrack)
                          TextButton(
                            onPressed: edition.isUpgrading
                                ? null
                                : () async {
                                    final upgraded = await ref
                                        .read(audioHandlerProvider)
                                        .tryFullAudio();
                                    if (mounted &&
                                        context.mounted &&
                                        !upgraded &&
                                        ref
                                                .read(audioHandlerProvider)
                                                .currentTrack
                                                ?.id ==
                                            track.id) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Chưa tìm được bản đầy đủ. Bạn có thể thử lại.',
                                          ),
                                        ),
                                      );
                                    }
                                  },
                            child: Text(
                              edition.isUpgrading
                                  ? 'Đang tải bản đầy đủ…'
                                  : 'Thử tải bản đầy đủ',
                            ),
                          ),
                      ],
                    ),
                  ),
                if (load.message case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                const SizedBox(height: 10),
                // Thanh tua thời gian
                Slider(
                  value: posData.position.inMilliseconds
                      .clamp(0, posData.duration.inMilliseconds)
                      .toDouble(),
                  max: posData.duration.inMilliseconds > 0
                      ? posData.duration.inMilliseconds.toDouble()
                      : 1.0,
                  activeColor: palette.primary,
                  onChanged: !canSeek || posData.duration == Duration.zero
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
                        _formatDuration(posData.position),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                        ),
                      ),
                      Text(
                        posData.duration == Duration.zero
                            ? '–:–'
                            : _formatDuration(posData.duration),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                // Điều khiển chính: Shuffle, Prev, Play/Pause, Next, Loop
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.shuffle_rounded,
                        color: shuffle ? palette.primary : Colors.white60,
                      ),
                      onPressed: () =>
                          ref.read(audioHandlerProvider).toggleShuffle(),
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
                        icon: load == TrackLoadState.loading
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
                        onPressed: load == TrackLoadState.loading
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
                      onPressed: () =>
                          ref.read(audioHandlerProvider).skipToNext(),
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
                      onPressed: () =>
                          ref.read(audioHandlerProvider).cycleLoopMode(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // Thanh công cụ phụ: Tốc độ phát, Hẹn giờ tắt nhạc, Hàng đợi phát
                GlassContainer(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      TextButton.icon(
                        onPressed: () => _showSpeedDialog(context, speed),
                        icon: const Icon(Icons.speed, size: 18),
                        label: Text('${speed}x'),
                      ),
                      TextButton.icon(
                        onPressed: () =>
                            _showSleepTimerSheet(context, sleepTimer),
                        icon: Icon(
                          Icons.bedtime_outlined,
                          size: 18,
                          color: sleepTimer.isActive ? palette.primary : null,
                        ),
                        label: Text(
                          sleepTimer.stopAfterCurrentTrack
                              ? 'Hết bài'
                              : (sleepTimer.remaining != null
                                    ? _formatDuration(sleepTimer.remaining!)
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
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildArtworkView(Track track, DynamicPaletteColors palette) {
    return Center(
      key: const ValueKey('artwork'),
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

  Widget _buildLyricsView(
    List<LyricLine> lyrics,
    int activeIdx,
    DynamicPaletteColors palette,
  ) {
    if (lyrics.isEmpty) {
      return Center(
        key: const ValueKey('no_lyrics'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 56,
              color: Colors.white.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 12),
            const Text(
              'Bài hát này chưa có lời đồng bộ (.lrc)',
              style: TextStyle(color: Colors.white60),
            ),
          ],
        ),
      );
    }

    return GlassContainer(
      key: const ValueKey('lyrics'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: ListView.builder(
        controller: _lyricsScrollController,
        itemCount: lyrics.length,
        itemBuilder: (context, index) {
          final line = lyrics[index];
          final isActive = index == activeIdx;
          return InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => ref.read(audioHandlerProvider).seek(line.timestamp),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: TextStyle(
                  fontSize: isActive ? 19 : 15.5,
                  fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
                  color: isActive
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.45),
                  height: 1.35,
                ),
                child: Text(line.text),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showSpeedDialog(BuildContext context, double currentSpeed) {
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

  void _showSleepTimerSheet(BuildContext context, SleepTimerState state) {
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
                          item.artist,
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
