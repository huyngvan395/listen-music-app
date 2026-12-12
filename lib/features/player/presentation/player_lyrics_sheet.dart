import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/app_audio_handler.dart';
import '../../../core/audio/player_providers.dart';
import '../../../core/data/lyrics_service.dart';
import '../../../core/models/lyric_line.dart';
import '../../../core/models/track.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/dynamic_palette_provider.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/lrc_parser.dart';
import '../../../core/utils/mix_chapter_parser.dart';
import 'share_lyric_card_sheet.dart';

class PlayerLyricsSheet extends ConsumerWidget {
  final bool startWithTracklist;

  const PlayerLyricsSheet({super.key, this.startWithTracklist = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider).valueOrNull;
    if (track == null) return const SizedBox.shrink();

    final chapters = ref.watch(currentTrackChaptersProvider);
    final load = ref.watch(trackLoadProvider).valueOrNull;
    final canSeek = load == TrackLoadState.ready;
    final currentChapter = canSeek || load == TrackLoadState.switching
        ? ref.watch(
            positionDataProvider.select((state) {
              final position = state.valueOrNull?.position ?? Duration.zero;
              return currentChapterAt(chapters, position);
            }),
          )
        : currentChapterAt(chapters, Duration.zero);
    final chapterIndex = currentChapter == null
        ? -1
        : chapters.indexOf(currentChapter);
    final chapterEnd = chapterIndex >= 0 && chapterIndex + 1 < chapters.length
        ? chapters[chapterIndex + 1].startTime
        : track.duration;
    final seek = canSeek ? ref.read(audioHandlerProvider).seek : null;
    final lyrics = _LyricsPanel(
      track: track,
      chapter: currentChapter,
      hasChapters: chapters.isNotEmpty,
      chapterEnd: chapterEnd,
      seek: seek,
    );

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.74,
        child: chapters.isEmpty
            ? Column(
                children: [
                  Text(
                    'Lời bài hát',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  Expanded(child: lyrics),
                ],
              )
            : DefaultTabController(
                key: ValueKey(track.id),
                length: 2,
                initialIndex: startWithTracklist ? 1 : 0,
                child: Column(
                  children: [
                    const TabBar(
                      tabs: [
                        Tab(text: 'Lời bài hát'),
                        Tab(text: 'Tracklist'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          lyrics,
                          ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
                            itemCount: chapters.length,
                            itemBuilder: (context, index) {
                              final chapter = chapters[index];
                              return ListTile(
                                selected: chapter == currentChapter,
                                selectedColor: AppTheme.secondary,
                                selectedTileColor: AppTheme.secondary
                                    .withValues(alpha: 0.12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                leading: Text(
                                  formatDuration(chapter.startTime),
                                ),
                                title: Text(chapter.title),
                                onTap: seek == null
                                    ? null
                                    : () => seek(chapter.startTime),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _LyricsPanel extends ConsumerWidget {
  final Track track;
  final MixChapter? chapter;
  final bool hasChapters;
  final Duration chapterEnd;
  final Future<void> Function(Duration)? seek;

  const _LyricsPanel({
    required this.track,
    required this.chapter,
    required this.hasChapters,
    required this.chapterEnd,
    required this.seek,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chapter = this.chapter;
    if (track.isLongMix && !hasChapters) {
      final description = track.description?.trim();
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
        children: [
          const Text('Bản Mix / Nonstop không có lời đồng bộ'),
          if (description != null && description.isNotEmpty) ...[
            const SizedBox(height: 16),
            SelectableText(description),
          ],
        ],
      );
    }
    if (hasChapters && chapter == null) {
      return const Center(child: Text('Chưa tới bài đầu tiên trong Tracklist'));
    }

    final LyricsRequest request = (
      title: chapter?.title ?? track.title,
      artist: chapter == null ? track.artist : '',
      duration: chapter == null ? track.duration : null,
      embeddedLrc: chapter == null ? track.lrcLyrics : null,
    );
    final result = ref.watch(lyricsProvider(request));
    void retry() {
      ref.read(lyricsServiceProvider).evict(request);
      ref.invalidate(lyricsProvider(request));
    }

    return result.when(
      skipLoadingOnRefresh: false,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) =>
          _LyricsEmpty(message: 'Chưa tải được lời bài hát', onRetry: retry),
      data: (lyrics) {
        if (lyrics == null) {
          return _LyricsEmpty(
            message: 'Chưa tìm thấy lời bài hát',
            onRetry: retry,
          );
        }
        final start = chapter?.startTime ?? Duration.zero;
        final lines = chapter == null
            ? lyrics.synced
            : lyrics.synced
                  .where((line) => start + line.timestamp < chapterEnd)
                  .toList();
        final plain = lyrics.plain;
        if (lines.isEmpty) {
          return plain == null
              ? _LyricsEmpty(
                  message: 'Chưa tìm thấy lời cho đoạn này',
                  onRetry: retry,
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: SelectableText(
                    plain,
                    style: const TextStyle(fontSize: 16, height: 1.6),
                  ),
                );
        }
        final seek = this.seek;
        final active = seek == null
            ? -1
            : ref.watch(
                positionDataProvider.select((state) {
                  final position = state.valueOrNull?.position ?? Duration.zero;
                  return LrcParser.activeIndexAt(lines, position - start);
                }),
              );
        return Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.only(left: 24, right: 14),
              title: Text(
                chapter?.title ?? track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                icon: const Icon(Icons.auto_awesome),
                tooltip: 'Chia sẻ Lyric Card',
                onPressed: () => _share(context, ref, lyrics, lines),
              ),
            ),
            Expanded(
              child: _TimedLyrics(
                key: ValueKey((track.id, chapter?.startTime)),
                lines: lines,
                activeIndex: active,
                onLineTap: seek == null
                    ? null
                    : (line) => seek(start + line.timestamp),
              ),
            ),
          ],
        );
      },
    );
  }

  void _share(
    BuildContext context,
    WidgetRef ref,
    SongLyrics lyrics,
    List<LyricLine> lines,
  ) {
    final palette =
        ref.read(dynamicPaletteProvider).valueOrNull ??
        DynamicPaletteColors.fallback;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ShareLyricCardSheet(
        track: chapter == null
            ? track
            : track.copyWith(
                title: lyrics.trackName ?? chapter!.title,
                artist: lyrics.artistName,
              ),
        lyrics: lines,
        palette: palette,
      ),
    );
  }
}

class _LyricsEmpty extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _LyricsEmpty({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          TextButton(onPressed: onRetry, child: const Text('Thử lại')),
        ],
      ),
    );
  }
}

class _TimedLyrics extends StatefulWidget {
  final List<LyricLine> lines;
  final int activeIndex;
  final ValueChanged<LyricLine>? onLineTap;

  const _TimedLyrics({
    super.key,
    required this.lines,
    required this.activeIndex,
    required this.onLineTap,
  });

  @override
  State<_TimedLyrics> createState() => _TimedLyricsState();
}

class _TimedLyricsState extends State<_TimedLyrics> {
  final _activeLine = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scrollToActiveLine();
  }

  @override
  void didUpdateWidget(covariant _TimedLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeIndex != widget.activeIndex) _scrollToActiveLine();
  }

  void _scrollToActiveLine() {
    if (widget.activeIndex < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final lineContext = _activeLine.currentContext;
      if (!mounted || lineContext == null) return;
      final line = lineContext.findRenderObject();
      if (line == null || !line.attached) return;
      Scrollable.maybeOf(lineContext)?.position.ensureVisible(
        line,
        alignment: 0.35,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < widget.lines.length; index++)
            InkWell(
              key: index == widget.activeIndex ? _activeLine : null,
              borderRadius: BorderRadius.circular(10),
              onTap: widget.onLineTap == null
                  ? null
                  : () => widget.onLineTap!(widget.lines[index]),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: TextStyle(
                    fontSize: index == widget.activeIndex ? 19 : 16,
                    fontWeight: index == widget.activeIndex
                        ? FontWeight.w800
                        : FontWeight.w500,
                    color: index == widget.activeIndex
                        ? AppTheme.secondary
                        : Colors.white70,
                    height: 1.4,
                  ),
                  child: Text(widget.lines[index].text),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
