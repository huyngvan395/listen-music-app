import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/player_providers.dart';
import '../../../core/data/curated_catalog.dart';
import '../../../core/data/music_repository.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/track_tile.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  SmartSearchResult _result = const SmartSearchResult();
  bool _isSearching = false;
  List<String> _history = [];

  @override
  void initState() {
    super.initState();
    _history = ref.read(musicRepositoryProvider).getSearchHistory();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() {
        _result = const SmartSearchResult();
        _isSearching = false;
      });
      return;
    }

    setState(() => _isSearching = true);
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final res = await ref.read(musicRepositoryProvider).smartSearch(value);
      if (mounted) {
        setState(() {
          _result = res;
          _isSearching = false;
        });
      }
    });
  }

  Future<void> _commitQuery(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _controller.text = trimmed;
    _controller.selection = TextSelection.collapsed(offset: trimmed.length);
    final updatedHistory =
        await ref.read(musicRepositoryProvider).addSearchHistory(trimmed);
    final res = await ref.read(musicRepositoryProvider).smartSearch(trimmed);
    if (mounted) {
      setState(() {
        _history = updatedHistory;
        _result = res;
        _isSearching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasQuery = _controller.text.trim().isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tìm kiếm thông minh'),
      ),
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
                hintText: 'Tìm bất kỳ bài hát, nghệ sĩ nào (VD: son tung, APT, Taylor Swift)...',
                hintStyle: const TextStyle(color: Colors.white54, fontSize: 14),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: hasQuery
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _controller.clear();
                          _onQueryChanged('');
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
            child: hasQuery ? _buildSearchResults() : _buildDiscoveryAndHistory(),
          ),
        ],
      ),
    );
  }

  Widget _buildDiscoveryAndHistory() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 130),
      children: [
        const Text(
          'Từ khóa thịnh hành',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: CuratedCatalog.trendingKeywords.map((kw) {
            return ActionChip(
              avatar: const Icon(Icons.trending_up, size: 16),
              label: Text(kw),
              onPressed: () => _commitQuery(kw),
            );
          }).toList(),
        ),
        const SizedBox(height: 24),
        if (_history.isNotEmpty) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Lịch sử tìm kiếm',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              TextButton(
                onPressed: () async {
                  await ref.read(musicRepositoryProvider).clearSearchHistory();
                  setState(() => _history = []);
                },
                child: const Text('Xóa tất cả'),
              ),
            ],
          ),
          ..._history.map(
            (item) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history, color: Colors.white54),
              title: Text(item),
              trailing: IconButton(
                icon: const Icon(Icons.close, size: 18, color: Colors.white54),
                onPressed: () async {
                  final updated = await ref
                      .read(musicRepositoryProvider)
                      .removeSearchHistory(item);
                  setState(() => _history = updated);
                },
              ),
              onTap: () => _commitQuery(item),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSearchResults() {
    if (_isSearching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_result.isEmpty) {
      return const Center(
        child: Text(
          'Không tìm thấy kết quả phù hợp.\nThử từ khóa khác nhé!',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white60),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 130),
      children: [
        if (_result.topTrack != null) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              'Kết quả hàng đầu',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: GlassContainer(
              padding: const EdgeInsets.all(12),
              child: InkWell(
                onTap: () {
                  ref.read(musicRepositoryProvider).addSearchHistory(
                        _controller.text,
                      );
                  ref.read(audioHandlerProvider).playTrack(_result.topTrack!);
                },
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CachedNetworkImage(
                        imageUrl: _result.topTrack!.coverUrl,
                        width: 68,
                        height: 68,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _result.topTrack!.title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Bài hát • ${_result.topTrack!.artist}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.play_circle_fill,
                      size: 40,
                      color: AppTheme.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (_result.tracks.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Text(
              'Bài hát',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          ..._result.tracks.map(
            (track) => TrackTile(
              track: track,
              onTap: () {
                ref
                    .read(musicRepositoryProvider)
                    .addSearchHistory(_controller.text);
                ref.read(audioHandlerProvider).setQueueAndPlay(
                      _result.tracks,
                      initialIndex: _result.tracks.indexOf(track),
                    );
              },
            ),
          ),
        ],
        if (_result.artists.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Text(
              'Nghệ sĩ',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _result.artists.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, idx) => Chip(
                avatar: const CircleAvatar(child: Icon(Icons.person, size: 16)),
                label: Text(_result.artists[idx]),
              ),
            ),
          ),
        ],
        if (_result.playlists.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Text(
              'Playlist',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          ..._result.playlists.map(
            (pl) => ListTile(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: CachedNetworkImage(
                  imageUrl: pl.coverUrl,
                  width: 48,
                  height: 48,
                  fit: BoxFit.cover,
                ),
              ),
              title: Text(pl.name),
              subtitle: Text('${pl.trackIds.length} bài hát'),
              onTap: () async {
                final all = await ref.read(catalogProvider.future);
                final plTracks =
                    all.where((t) => pl.trackIds.contains(t.id)).toList();
                if (plTracks.isNotEmpty) {
                  await ref
                      .read(audioHandlerProvider)
                      .setQueueAndPlay(plTracks);
                }
              },
            ),
          ),
        ],
      ],
    );
  }
}
