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
import '../../../core/utils/track_metadata_cleaner.dart';
import 'mix_tracklist_panel.dart';
import 'share_lyric_card_sheet.dart';

/// Widget tái sử dụng cho cả BottomSheet/Route trên Mobile và cột phải trên Web/Desktop.
class PlayerLyricsOrChaptersPanel extends ConsumerWidget {
  final bool showHeading;
  final bool embeddedDesktop;

  const PlayerLyricsOrChaptersPanel({
    super.key,
    this.showHeading = true,
    this.embeddedDesktop = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider).valueOrNull;
    if (track == null) return const SizedBox.shrink();

    final mix = ref.watch(currentTrackMixProvider);
    final load = ref.watch(trackLoadProvider).valueOrNull;
    final canSeek = load == TrackLoadState.ready;
    final seek = canSeek ? ref.read(audioHandlerProvider).seek : null;

    return Column(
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
                  embeddedDesktop: embeddedDesktop,
                ),
        ),
      ],
    );
  }
}

class PlayerLyricsSheet extends StatelessWidget {
  final bool showHeading;

  const PlayerLyricsSheet({super.key, this.showHeading = true});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.74,
        child: PlayerLyricsOrChaptersPanel(showHeading: showHeading),
      ),
    );
  }
}

class _LyricsPanel extends ConsumerStatefulWidget {
  final Track track;
  final Future<void> Function(Duration)? seek;
  final bool embeddedDesktop;

  const _LyricsPanel({
    super.key,
    required this.track,
    required this.seek,
    this.embeddedDesktop = false,
  });

  @override
  ConsumerState<_LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends ConsumerState<_LyricsPanel> {
  static final Map<String, Duration> _sessionOffsets = {};

  late final _titleController = TextEditingController(
    text: TrackMetadataCleaner.parseTrackMeta(
      widget.track.title,
      widget.track.artist,
    ).title,
  );
  String? _manualTitle;
  LyricsCandidate? _selectedCandidate;
  bool? _followMusic;
  late Track _lookup = widget.track;
  bool _showManualEdit = false;

  Duration get _userOffset => _sessionOffsets[widget.track.id] ?? Duration.zero;

  void _updateOffset(Duration delta) {
    setState(() {
      _sessionOffsets[widget.track.id] = _userOffset + delta;
    });
  }

  void _resetOffset() {
    setState(() {
      _sessionOffsets[widget.track.id] = Duration.zero;
    });
  }

  @override
  void didUpdateWidget(covariant _LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Trình phát chỉnh lại thời lượng vài mili-giây khi tải xong; không tìm lại lời
    // chỉ vì thay đổi đó.
    final track = widget.track;
    if (track.waveformUrl != _lookup.waveformUrl ||
        (track.duration - _lookup.duration).abs() >
            const Duration(seconds: 1)) {
      _lookup = track;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  LyricsRequest _request([String? manual]) => (
    title: manual ?? _lookup.title,
    artist: _lookup.artist,
    duration: _lookup.duration,
    waveformUrl: _lookup.waveformUrl,
  );

  void _retry(String value) {
    final title = value.trim();
    final manual = title.isNotEmpty ? title : _manualTitle;
    final request = _request(manual);
    ref.read(lyricsServiceProvider).evict(request);
    ref.invalidate(lyricsProvider(request));
    setState(() {
      _selectedCandidate = null;
      _followMusic = null;
      _showManualEdit = false;
      if (manual != _manualTitle) {
        _manualTitle = manual;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_showManualEdit) {
      return _lookupForm('Nhập tên bài hát để tìm lại lời');
    }
    final result = ref.watch(lyricsProvider(_request(_manualTitle)));
    return result.when(
      skipLoadingOnRefresh: false,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => _lookupForm('Chưa tải được lời bài hát'),
      data: (lyrics) => lyrics == null
          ? _lookupForm('Chưa tìm thấy lời bài hát')
          : _buildLyrics(
              _selectedCandidate != null
                  ? lyrics.selectCandidate(_selectedCandidate!)
                  : lyrics,
            ),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton(
                    onPressed: () => _retry(_titleController.text),
                    child: const Text('Tìm lại lời'),
                  ),
                  if (_showManualEdit) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => setState(() => _showManualEdit = false),
                      child: const Text('Hủy'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLyrics(SongLyrics lyrics) {
    final lines = lyrics.synced;
    final unverified = lyrics.timing == LyricsTiming.unverified;
    final followMusic = _followMusic ?? !unverified;
    final hasSynced = lines.isNotEmpty && followMusic;

    final seek = widget.seek;
    final userOffset = _userOffset;
    final active = !hasSynced || seek == null
        ? -1
        : ref.watch(
            smoothPositionProvider.select((state) {
              final position = state.valueOrNull?.position ?? Duration.zero;
              return LrcParser.activeIndexAt(
                lines,
                position,
                userOffset: userOffset,
              );
            }),
          );

    final offsetSec = (userOffset.inMilliseconds / 1000).toStringAsFixed(1);

    return Column(
      children: [
        // Thanh công cụ chỉnh nhịp, đổi bản lời & sửa tên bài
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              if (hasSynced)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Lùi nhịp 0.5s',
                        onPressed: () =>
                            _updateOffset(const Duration(milliseconds: -500)),
                        icon: const Text(
                          '-0.5s',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Lùi nhịp 0.2s',
                        onPressed: () =>
                            _updateOffset(const Duration(milliseconds: -200)),
                        icon: const Text(
                          '-0.2s',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: _resetOffset,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Text(
                            '${offsetSec}s',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: userOffset == Duration.zero
                                  ? Colors.white70
                                  : AppTheme.secondary,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Tăng nhịp 0.2s',
                        onPressed: () =>
                            _updateOffset(const Duration(milliseconds: 200)),
                        icon: const Text(
                          '+0.2s',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Tăng nhịp 0.5s',
                        onPressed: () =>
                            _updateOffset(const Duration(milliseconds: 500)),
                        icon: const Text(
                          '+0.5s',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (lyrics.candidates.length >= 2)
                    TextButton.icon(
                      onPressed: () =>
                          _showCandidatePicker(lyrics.candidates),
                      icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                      label: const Text('Đổi bản lời'),
                    ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 19),
                    tooltip: 'Sửa tên bài để tìm lời',
                    onPressed: () => setState(() => _showManualEdit = true),
                  ),
                  if (lines.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.auto_awesome, size: 20),
                      tooltip: 'Chia sẻ Lyric Card',
                      onPressed: () => _share(lines),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (lyrics.matchedTitle != null && lyrics.matchedTitle!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Row(
              children: [
                Icon(
                  Icons.verified_outlined,
                  size: 14,
                  color: Colors.white.withValues(alpha: 0.55),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    [
                      lyrics.matchedTitle!,
                      if (lyrics.matchedArtist != null &&
                          lyrics.matchedArtist!.isNotEmpty)
                        lyrics.matchedArtist!,
                      lyrics.source,
                      if (lyrics.duration != null)
                        formatDuration(lyrics.duration!),
                      if (lyrics.timing == LyricsTiming.aligned)
                        'Tự khớp nhịp',
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (unverified && lines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Colors.amber.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.info_outline,
                    size: 16,
                    color: Colors.amber,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      followMusic
                          ? 'Nhịp lời có thể lệch vì khác bản thu'
                          : 'Lời thuộc bản thu khác nên không chạy theo nhạc',
                      style: const TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        setState(() => _followMusic = !followMusic),
                    child: Text(
                      followMusic ? 'Lời tĩnh' : 'Vẫn chạy',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: !hasSynced
              ? SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: SelectableText(
                    lines.isNotEmpty
                        ? lines.map((l) => l.text).join('\n')
                        : (lyrics.plain ?? ''),
                    style: TextStyle(
                      fontSize: widget.embeddedDesktop ? 18 : 16,
                      height: 1.65,
                      color: Colors.white.withValues(alpha: 0.88),
                    ),
                  ),
                )
              : _TimedLyrics(
                  key: ValueKey((_manualTitle, _selectedCandidate)),
                  lines: lines,
                  activeIndex: active,
                  embeddedDesktop: widget.embeddedDesktop,
                  onLineTap: seek == null
                      ? null
                      : (line) {
                          final target = line.timestamp - userOffset;
                          seek(target < Duration.zero ? Duration.zero : target);
                        },
                ),
        ),
      ],
    );
  }

  void _showCandidatePicker(List<LyricsCandidate> candidates) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          itemCount: candidates.length + 1,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, index) {
            if (index == 0) {
              return const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'Chọn bản lời phù hợp nhất',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              );
            }
            final c = candidates[index - 1];
            final durStr = c.duration != null
                ? formatDuration(c.duration!)
                : '--:--';
            final deltaSec = c.duration != null &&
                    widget.track.duration > Duration.zero
                ? c.duration!.inSeconds - widget.track.duration.inSeconds
                : null;
            final deltaLabel = deltaSec == null
                ? ''
                : c.timing == LyricsTiming.aligned
                ? ' • Tự khớp nhịp'
                : deltaSec.abs() <= 3
                ? ' • Khớp thời lượng'
                : ' • Lệch ${deltaSec > 0 ? '+$deltaSec' : '$deltaSec'}s';
            return ListTile(
              title: Text(c.trackName),
              subtitle: Text(
                '${c.artistName} • $durStr$deltaLabel • ${c.source}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Chip(
                label: Text(
                  c.isSynced && c.timing != LyricsTiming.unverified
                      ? 'Đồng bộ'
                      : 'Lời tĩnh',
                  style: const TextStyle(fontSize: 11),
                ),
              ),
              onTap: () {
                setState(() {
                  _selectedCandidate = c;
                  _followMusic = null;
                });
                Navigator.pop(ctx);
              },
            );
          },
        ),
      ),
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
  final bool embeddedDesktop;
  final ValueChanged<LyricLine>? onLineTap;

  const _TimedLyrics({
    super.key,
    required this.lines,
    required this.activeIndex,
    this.embeddedDesktop = false,
    required this.onLineTap,
  });

  @override
  State<_TimedLyrics> createState() => _TimedLyricsState();
}

class _TimedLyricsState extends State<_TimedLyrics> {
  final _activeLine = GlobalKey();
  DateTime _pauseAutoScrollUntil = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _scrollToActiveLine();
  }

  @override
  void didUpdateWidget(covariant _TimedLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeIndex != widget.activeIndex) {
      _scrollToActiveLine();
    }
  }

  void _scrollToActiveLine() {
    if (widget.activeIndex < 0) return;
    if (DateTime.now().isBefore(_pauseAutoScrollUntil)) return;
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
    final scrollView = NotificationListener<UserScrollNotification>(
      onNotification: (_) {
        _pauseAutoScrollUntil = DateTime.now().add(const Duration(seconds: 4));
        return false;
      },
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          widget.embeddedDesktop ? 24 : 16,
          widget.embeddedDesktop ? 20 : 8,
          widget.embeddedDesktop ? 24 : 16,
          widget.embeddedDesktop ? 40 : 24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < widget.lines.length; index++)
              InkWell(
                key: index == widget.activeIndex ? _activeLine : null,
                borderRadius: BorderRadius.circular(12),
                onTap: widget.onLineTap == null
                    ? null
                    : () => widget.onLineTap!(widget.lines[index]),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: widget.embeddedDesktop ? 12 : 10,
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 220),
                    style: TextStyle(
                      fontSize: widget.embeddedDesktop
                          ? (index == widget.activeIndex ? 23 : 17.5)
                          : (index == widget.activeIndex ? 19 : 16),
                      fontWeight: index == widget.activeIndex
                          ? FontWeight.w800
                          : FontWeight.w500,
                      color: index == widget.activeIndex
                          ? Colors.white
                          : Colors.white.withValues(
                              alpha: widget.embeddedDesktop ? 0.45 : 0.65,
                            ),
                      height: 1.4,
                    ),
                    child: Text(widget.lines[index].text),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (!widget.embeddedDesktop) return scrollView;

    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0.0, 0.08, 0.90, 1.0],
      ).createShader(bounds),
      blendMode: BlendMode.dstIn,
      child: scrollView,
    );
  }
}
