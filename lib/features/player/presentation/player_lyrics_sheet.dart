import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/app_audio_handler.dart';
import '../../../core/audio/player_providers.dart';
import '../../../core/data/lyrics_service.dart';
import '../../../core/models/lyric_line.dart';
import '../../../core/models/track.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/dynamic_palette_provider.dart';
import '../../../core/utils/lrc_parser.dart';
import '../../../core/utils/track_metadata_cleaner.dart';
import 'mix_tracklist_panel.dart';
import 'share_lyric_card_sheet.dart';

class PlayerLyricsSheet extends ConsumerWidget {
  final bool showHeading;

  const PlayerLyricsSheet({super.key, this.showHeading = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider).valueOrNull;
    if (track == null) return const SizedBox.shrink();

    final mix = ref.watch(currentTrackMixProvider);
    final load = ref.watch(trackLoadProvider).valueOrNull;
    final canSeek = load == TrackLoadState.ready;
    final seek = canSeek ? ref.read(audioHandlerProvider).seek : null;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.74,
        child: Column(
          children: [
            if (showHeading) ...[
              Text(
                mix.isMix ? mixTracklistTitle : 'Lời bài hát',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: mix.isMix
                  ? MixTracklistPanel(
                      key: ValueKey(track.id),
                      mix: mix,
                      duration: track.duration,
                      description: track.description,
                      followPosition:
                          canSeek || load == TrackLoadState.switching,
                      seek: seek,
                    )
                  : _LyricsPanel(
                      key: ValueKey(track.id),
                      track: track,
                      seek: seek,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LyricsPanel extends ConsumerStatefulWidget {
  final Track track;
  final Future<void> Function(Duration)? seek;

  const _LyricsPanel({super.key, required this.track, required this.seek});

  @override
  ConsumerState<_LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends ConsumerState<_LyricsPanel> {
  late final _titleController = TextEditingController(
    text: TrackMetadataCleaner.parseTrackMeta(
      widget.track.title,
      widget.track.artist,
    ).title,
  );
  String? _manualTitle;

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  LyricsRequest _request([String? manual]) => (
    title: manual ?? widget.track.title,
    artist: widget.track.artist,
    duration: widget.track.duration,
    embeddedLrc: manual == null ? widget.track.lrcLyrics : null,
  );

  void _retry(String value) {
    final title = value.trim();
    final manual = title.isNotEmpty ? title : _manualTitle;
    final request = _request(manual);
    ref.read(lyricsServiceProvider).evict(request);
    if (manual == _manualTitle) {
      ref.invalidate(lyricsProvider(request));
    } else {
      setState(() => _manualTitle = manual);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(lyricsProvider(_request(_manualTitle)));
    return result.when(
      skipLoadingOnRefresh: false,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => _lookupForm('Chưa tải được lời bài hát'),
      data: (lyrics) => lyrics == null
          ? _lookupForm('Chưa tìm thấy lời bài hát')
          : _buildLyrics(lyrics),
    );
  }

  Widget _lookupForm(String message) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Sửa tên bài để tìm lời',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.search,
                onSubmitted: _retry,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _retry(_titleController.text),
                child: const Text('Tìm lại lời'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLyrics(SongLyrics lyrics) {
    if (lyrics.synced.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: SelectableText(
          lyrics.plain ?? '',
          style: const TextStyle(fontSize: 16, height: 1.6),
        ),
      );
    }
    final lines = lyrics.synced;
    final seek = widget.seek;
    final active = seek == null
        ? -1
        : ref.watch(
            positionDataProvider.select((state) {
              final position = state.valueOrNull?.position ?? Duration.zero;
              return LrcParser.activeIndexAt(lines, position);
            }),
          );
    return Column(
      children: [
        ListTile(
          contentPadding: const EdgeInsets.only(left: 24, right: 14),
          title: Text(
            _manualTitle ?? widget.track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton(
            icon: const Icon(Icons.auto_awesome),
            tooltip: 'Chia sẻ Lyric Card',
            onPressed: () => _share(lines),
          ),
        ),
        Expanded(
          child: _TimedLyrics(
            key: ValueKey(_manualTitle),
            lines: lines,
            activeIndex: active,
            onLineTap: seek == null ? null : (line) => seek(line.timestamp),
          ),
        ),
      ],
    );
  }

  void _share(List<LyricLine> lines) {
    final palette =
        ref.read(dynamicPaletteProvider).valueOrNull ??
        DynamicPaletteColors.fallback;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ShareLyricCardSheet(
        track: widget.track.copyWith(title: _manualTitle),
        lyrics: lines,
        palette: palette,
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
