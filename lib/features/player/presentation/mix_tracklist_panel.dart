import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/player_providers.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/mix_chapter_parser.dart';

const mixTracklistTitle = 'Danh sách bài trong Mix / Mashup';

class MixTracklistPanel extends ConsumerWidget {
  final MixTrackData mix;
  final Duration duration;
  final String? description;
  final bool followPosition;
  final Future<void> Function(Duration)? seek;

  const MixTracklistPanel({
    super.key,
    required this.mix,
    required this.duration,
    required this.description,
    required this.followPosition,
    required this.seek,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (mix.loading) return const Center(child: CircularProgressIndicator());
    final chapters = mix.chapters;
    if (chapters.isEmpty) {
      final text = description?.trim();
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Bản Mix / Mashup này chưa có danh sách mốc bài hát từ tác giả',
          ),
          if (text != null && text.isNotEmpty) ...[
            const SizedBox(height: 16),
            SelectableText(text),
          ],
        ],
      );
    }
    final activeIndex = followPosition
        ? ref.watch(
            positionDataProvider.select((value) {
              final position = value.valueOrNull?.position ?? Duration.zero;
              return currentChapterIndexAt(chapters, position);
            }),
          )
        : currentChapterIndexAt(chapters, Duration.zero);
    final chapter = activeIndex >= 0 ? chapters[activeIndex] : null;
    final next = activeIndex + 1;
    final end = next < chapters.length ? chapters[next].startTime : duration;
    return Column(
      children: [
        _SegmentBanner(
          chapter: chapter,
          index: activeIndex,
          count: chapters.length,
          end: end,
          followPosition: followPosition,
        ),
        Expanded(
          child: _ChapterList(
            chapters: chapters,
            activeIndex: activeIndex,
            seek: seek,
          ),
        ),
      ],
    );
  }
}

class _SegmentBanner extends ConsumerWidget {
  final MixChapter? chapter;
  final int index;
  final int count;
  final Duration end;
  final bool followPosition;

  const _SegmentBanner({
    required this.chapter,
    required this.index,
    required this.count,
    required this.end,
    required this.followPosition,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = chapter;
    final theme = Theme.of(context);
    final start = active?.startTime ?? Duration.zero;
    final length = (end - start).inMilliseconds;
    final position = active != null && followPosition
        ? ref.watch(
            positionDataProvider.select((value) => value.valueOrNull?.position),
          )
        : null;
    final progress = length > 0
        ? ((position ?? start) - start).inMilliseconds.clamp(0, length) / length
        : 0.0;

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active != null) ...[
              Text(
                'Khúc ${index + 1}/$count${active.isEstimated ? ' • Mốc ước lượng' : ''}',
                style: theme.textTheme.labelMedium,
              ),
              const SizedBox(height: 6),
            ],
            Text(
              active?.title ?? 'Chưa tới khúc đầu tiên',
              style: theme.textTheme.headlineSmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (active != null) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: progress,
                semanticsLabel: 'Tiến trình khúc đang phát',
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChapterList extends StatefulWidget {
  final List<MixChapter> chapters;
  final int activeIndex;
  final Future<void> Function(Duration)? seek;

  const _ChapterList({
    required this.chapters,
    required this.activeIndex,
    required this.seek,
  });

  @override
  State<_ChapterList> createState() => _ChapterListState();
}

class _ChapterListState extends State<_ChapterList> {
  static const _rowHeight = 64.0;
  final _controller = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollToActive();
  }

  @override
  void didUpdateWidget(covariant _ChapterList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeIndex != oldWidget.activeIndex) _scrollToActive();
  }

  void _scrollToActive() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final scroll = _controller.position;
      final offset =
          (widget.activeIndex * _rowHeight - scroll.viewportDimension * 0.3)
              .clamp(0.0, scroll.maxScrollExtent);
      _controller.animateTo(
        offset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.secondary;
    final seek = widget.seek;
    return ListView.builder(
      controller: _controller,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      itemExtent: _rowHeight,
      itemCount: widget.chapters.length,
      itemBuilder: (context, index) {
        final chapter = widget.chapters[index];
        return ListTile(
          selected: index == widget.activeIndex,
          selectedColor: color,
          selectedTileColor: color.withValues(alpha: 0.14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          leading: Text(formatDuration(chapter.startTime)),
          title: Text(
            chapter.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: seek == null ? null : () => seek(chapter.startTime),
        );
      },
    );
  }
}
