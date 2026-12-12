import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/audio/player_providers.dart';
import '../../../core/data/music_repository.dart';
import '../../../core/models/playlist.dart';
import '../../../core/models/track.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/track_tile.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalogAsync = ref.watch(catalogProvider);
    final favoriteIds = ref.watch(favoritesProvider);
    final recentIds = ref.watch(recentTracksProvider);
    final playlistsAsync = ref.watch(playlistsProvider);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Thư viện cá nhân'),
          actions: [
            IconButton(
              icon: const Icon(Icons.playlist_add_rounded),
              tooltip: 'Tạo Playlist mới',
              onPressed: () => _showCreatePlaylistDialog(context, ref),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Yêu thích'),
              Tab(text: 'Playlist'),
              Tab(text: 'Nghe gần đây'),
            ],
          ),
        ),
        body: catalogAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Lỗi: $e')),
          data: (_) {
            final allTracks = ref
                .read(musicRepositoryProvider)
                .getKnownTracks();
            final favTracks = allTracks
                .where((t) => favoriteIds.contains(t.id))
                .toList();

            final trackMap = {for (final t in allTracks) t.id: t};
            final recentTracks = recentIds
                .map((id) => trackMap[id])
                .whereType<Track>()
                .toList();

            return TabBarView(
              children: [
                // Tab Yêu thích
                favTracks.isEmpty
                    ? const Center(
                        child: Text(
                          'Chưa có bài hát yêu thích nào.\nHãy bấm trái tim ở bài hát bạn thích!',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white60),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 130, top: 8),
                        itemCount: favTracks.length,
                        itemBuilder: (_, idx) => TrackTile(
                          track: favTracks[idx],
                          onTap: () => ref
                              .read(audioHandlerProvider)
                              .setQueueAndPlay(favTracks, initialIndex: idx),
                        ),
                      ),

                // Tab Playlist
                playlistsAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('Lỗi: $e')),
                  data: (playlists) => ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 130),
                    itemCount: playlists.length + 1,
                    itemBuilder: (context, idx) {
                      if (idx == 0) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _showCreatePlaylistDialog(context, ref),
                            icon: const Icon(Icons.add),
                            label: const Text('Tạo Playlist mới'),
                          ),
                        );
                      }
                      final pl = playlists[idx - 1];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: CachedNetworkImage(
                              imageUrl: pl.coverUrl,
                              width: 52,
                              height: 52,
                              fit: BoxFit.cover,
                            ),
                          ),
                          title: Text(
                            pl.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${pl.trackIds.length} bài hát${pl.isUserCreated ? " • Cá nhân" : ""}',
                          ),
                          trailing: IconButton(
                            icon: const Icon(
                              Icons.play_circle_fill,
                              color: AppTheme.primary,
                              size: 32,
                            ),
                            onPressed: () =>
                                _playPlaylist(context, ref, pl, allTracks),
                          ),
                          onTap: () => context.push(
                            Uri(
                              pathSegments: ['', 'playlist', pl.id],
                            ).toString(),
                          ),
                        ),
                      );
                    },
                  ),
                ),

                // Tab Nghe gần đây
                recentTracks.isEmpty
                    ? const Center(
                        child: Text(
                          'Chưa có lịch sử nghe nhạc gần đây.',
                          style: TextStyle(color: Colors.white60),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 130, top: 8),
                        itemCount: recentTracks.length,
                        itemBuilder: (_, idx) => TrackTile(
                          track: recentTracks[idx],
                          onTap: () => ref
                              .read(audioHandlerProvider)
                              .setQueueAndPlay(recentTracks, initialIndex: idx),
                        ),
                      ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _playPlaylist(
    BuildContext context,
    WidgetRef ref,
    Playlist pl,
    List<Track> allTracks,
  ) async {
    final tracks = _playlistTracks(pl, allTracks);
    if (tracks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Playlist này chưa có bài hát nào')),
      );
      return;
    }
    await ref.read(audioHandlerProvider).setQueueAndPlay(tracks);
  }

  void _showCreatePlaylistDialog(BuildContext context, WidgetRef ref) {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Tạo Playlist mới'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Tên playlist'),
              autofocus: true,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: descCtrl,
              decoration: const InputDecoration(labelText: 'Mô tả (tùy chọn)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              await ref
                  .read(playlistsProvider.notifier)
                  .createPlaylist(nameCtrl.text, description: descCtrl.text);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Tạo'),
          ),
        ],
      ),
    );
  }
}

class PlaylistScreen extends ConsumerWidget {
  final String id;

  const PlaylistScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    final catalog = ref.watch(catalogProvider);
    final playlist = playlists.valueOrNull
        ?.where((item) => item.id == id)
        .firstOrNull;
    final tracks = playlist == null
        ? const <Track>[]
        : _playlistTracks(
            playlist,
            ref.watch(musicRepositoryProvider).getKnownTracks(),
          );

    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/library'),
        ),
        title: Text(playlist?.name ?? 'Playlist'),
        actions: [
          if (tracks.isNotEmpty)
            IconButton(
              tooltip: 'Phát playlist',
              icon: const Icon(Icons.play_arrow),
              onPressed: () =>
                  ref.read(audioHandlerProvider).setQueueAndPlay(tracks),
            ),
        ],
      ),
      body:
          playlists.isLoading ||
              (tracks.isEmpty && playlist != null && catalog.isLoading)
          ? const Center(child: CircularProgressIndicator())
          : playlist == null
          ? const Center(child: Text('Không tìm thấy playlist'))
          : tracks.isEmpty
          ? const Center(child: Text('Chưa có bài hát trong playlist này'))
          : ListView(
              children: [
                if (playlist.description.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Text(playlist.description),
                  ),
                for (final (index, track) in tracks.indexed)
                  TrackTile(
                    track: track,
                    onTap: () => ref
                        .read(audioHandlerProvider)
                        .setQueueAndPlay(tracks, initialIndex: index),
                  ),
              ],
            ),
    );
  }
}

List<Track> _playlistTracks(Playlist playlist, List<Track> tracks) {
  final byId = {for (final track in tracks) track.id: track};
  return [for (final id in playlist.trackIds) ?byId[id]];
}
