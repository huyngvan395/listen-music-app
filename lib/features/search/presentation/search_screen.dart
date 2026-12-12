import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/audio/player_providers.dart';
import '../../../core/data/curated_catalog.dart';
import '../../../core/data/music_repository.dart';
import '../../../core/models/track.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/track_tile.dart';

class SearchScreen extends ConsumerStatefulWidget {
  final String initialQuery;

  const SearchScreen({super.key, this.initialQuery = ''});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  CancelToken? _request;
  SmartSearchResult _result = const SmartSearchResult();
  String _query = '';
  bool _loading = false;
  bool _loadingMore = false;
  bool _failed = false;
  List<String> _history = [];

  MusicRepository get _repository => ref.read(musicRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _history = _repository.getSearchHistory();
    if (widget.initialQuery.trim().isNotEmpty) {
      _applyRouteQuery(widget.initialQuery);
    }
  }

  @override
  void didUpdateWidget(covariant SearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialQuery != oldWidget.initialQuery) {
      _applyRouteQuery(widget.initialQuery);
    }
  }

  void _applyRouteQuery(String query) {
    _setQueryText(query);
    _onQueryChanged(query, immediately: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _request?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value, {bool immediately = false}) {
    final query = value.trim();
    if (query == _query) {
      if (immediately && (_debounce?.isActive ?? false)) {
        _debounce?.cancel();
        unawaited(_fetchResults());
      }
      return;
    }

    _debounce?.cancel();
    _request?.cancel();
    setState(() {
      _query = query;
      _result = query.isEmpty
          ? const SmartSearchResult()
          : _repository.localSearch(query);
      _loading = query.isNotEmpty;
      _loadingMore = false;
      _failed = false;
    });
    if (query.isEmpty) return;
    if (immediately) {
      unawaited(_fetchResults());
    } else {
      _debounce = Timer(const Duration(milliseconds: 450), _fetchResults);
    }
  }

  Future<void> _fetchResults({bool more = false}) async {
    if (_query.isEmpty || (more && (_loading || _loadingMore))) return;
    final request = CancelToken();
    _request?.cancel();
    _request = request;
    setState(() {
      _loading = !more;
      _loadingMore = more;
      _failed = false;
    });
    try {
      final result = await _repository.smartSearch(
        _query,
        previous: more ? _result : null,
        cancelToken: request,
      );
      if (mounted && !request.isCancelled) setState(() => _result = result);
    } on Exception {
      if (mounted && !request.isCancelled) setState(() => _failed = true);
    } finally {
      if (mounted && !request.isCancelled) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _saveQuery(String query) async {
    final history = await _repository.addSearchHistory(query);
    if (mounted) setState(() => _history = history);
  }

  void _commitQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _setQueryText(trimmed);
    _onQueryChanged(trimmed, immediately: true);
    if (widget.initialQuery != trimmed) {
      context.go(
        Uri(path: '/search', queryParameters: {'q': trimmed}).toString(),
      );
    }
    unawaited(_saveQuery(trimmed));
  }

  void _setQueryText(String value) {
    _controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void _playResult(int index) {
    FocusScope.of(context).unfocus();
    unawaited(_saveQuery(_query));
    unawaited(
      ref
          .read(audioHandlerProvider)
          .setQueueAndPlay(_result.tracks, initialIndex: index),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tìm kiếm')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              controller: _controller,
              onChanged: _onQueryChanged,
              onSubmitted: _commitQuery,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Tên bài hát hoặc nghệ sĩ',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        tooltip: 'Xóa từ khóa',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _controller.clear();
                          _onQueryChanged('');
                          if (widget.initialQuery.isNotEmpty) {
                            context.go('/search');
                          }
                        },
                      )
                    : null,
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: _query.isEmpty
                ? _buildDiscoveryAndHistory()
                : _buildResults(),
          ),
        ],
      ),
    );
  }

  Widget _buildDiscoveryAndHistory() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        const Text(
          'Từ khóa thịnh hành',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final keyword in CuratedCatalog.trendingKeywords)
              ActionChip(
                avatar: const Icon(Icons.trending_up, size: 16),
                label: Text(keyword),
                onPressed: () => _commitQuery(keyword),
              ),
          ],
        ),
        if (_history.isNotEmpty) ...[
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Lịch sử tìm kiếm',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              TextButton(
                onPressed: () async {
                  await _repository.clearSearchHistory();
                  if (mounted) setState(() => _history = []);
                },
                child: const Text('Xóa tất cả'),
              ),
            ],
          ),
          for (final item in _history)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history, color: Colors.white54),
              title: Text(item),
              trailing: IconButton(
                tooltip: 'Xóa từ khóa này',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () async {
                  final history = await _repository.removeSearchHistory(item);
                  if (mounted) setState(() => _history = history);
                },
              ),
              onTap: () => _commitQuery(item),
            ),
        ],
      ],
    );
  }

  Widget _buildResults() {
    final tracks = _result.tracks;
    return CustomScrollView(
      key: ValueKey(_query),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (_loading)
          const SliverToBoxAdapter(child: LinearProgressIndicator()),
        if (_result.hasSourceErrors)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                'Một số nguồn nhạc tạm thời không phản hồi.',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          ),
        if (!_loading && _result.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _failed || _result.hasSourceErrors
                    ? 'Chưa tải được kết quả. Bạn có thể thử lại.'
                    : 'Chưa tìm thấy bài hát phù hợp. Thử tên bài hát hoặc nghệ sĩ khác.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ),
        if (tracks.isNotEmpty) ...[
          _heading('Kết quả hàng đầu'),
          SliverToBoxAdapter(
            child: TrackTile(track: tracks.first, onTap: () => _playResult(0)),
          ),
        ],
        if (_result.artists.isNotEmpty)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 54,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _result.artists.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, index) {
                  final artist = _result.artists[index];
                  return ActionChip(
                    avatar: const Icon(Icons.person_outline, size: 18),
                    label: Text(artist),
                    onPressed: () => _commitQuery(artist),
                  );
                },
              ),
            ),
          ),
        if (tracks.length > 1) ...[
          _heading('Bài hát'),
          SliverList.builder(
            itemCount: tracks.length - 1,
            itemBuilder: (_, index) => TrackTile(
              key: ValueKey(tracks[index + 1].id),
              track: tracks[index + 1],
              onTap: () => _playResult(index + 1),
            ),
          ),
        ],
        if (_result.playlists.isNotEmpty) ...[
          _heading('Playlist'),
          SliverList.list(
            children: [
              for (final playlist in _result.playlists)
                ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: CachedNetworkImage(
                      imageUrl: playlist.coverUrl,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const Icon(Icons.queue_music),
                    ),
                  ),
                  title: Text(playlist.name),
                  subtitle: Text('${playlist.trackIds.length} bài hát'),
                  onTap: () {
                    final known = {
                      for (final track in _repository.getKnownTracks())
                        track.id: track,
                    };
                    final tracks = playlist.trackIds
                        .map((id) => known[id])
                        .whereType<Track>()
                        .toList();
                    if (tracks.isNotEmpty) {
                      ref.read(audioHandlerProvider).setQueueAndPlay(tracks);
                    }
                  },
                ),
            ],
          ),
        ],
        if (_result.hasMore || _failed)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: OutlinedButton(
                onPressed: _loading || _loadingMore
                    ? null
                    : () => _fetchResults(more: _result.hasMore),
                child: Text(
                  _loadingMore
                      ? 'Đang tải thêm…'
                      : _failed || (_result.isEmpty && _result.hasSourceErrors)
                      ? 'Thử lại'
                      : 'Tải thêm kết quả',
                ),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }

  Widget _heading(String label) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(
          label,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
