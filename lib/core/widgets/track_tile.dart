import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../audio/player_providers.dart';
import '../models/track.dart';
import '../theme/app_theme.dart';

class TrackTile extends ConsumerWidget {
  final Track track;
  final VoidCallback onTap;
  final int? rank;
  final Widget? trailing;

  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.rank,
    this.trailing,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = ref.watch(
      currentTrackProvider.select((value) => value.valueOrNull?.id == track.id),
    );
    final isFavorite = ref.watch(
      favoritesProvider.select((ids) => ids.contains(track.id)),
    );
    final duration = track.duration;
    final subtitle = [
      if (duration > Duration.zero)
        '${duration.inMinutes.toString().padLeft(2, '0')}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}',
      track.artist,
      track.genre.label,
    ].join(' • ');

    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (rank != null)
            SizedBox(
              width: 28,
              child: Text(
                '#$rank',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                  color: rank! <= 3
                      ? _rankColor(rank!)
                      : Colors.white.withValues(alpha: 0.55),
                ),
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: CachedNetworkImage(
              imageUrl: track.coverUrl,
              width: 52,
              height: 52,
              fit: BoxFit.cover,
              placeholder: (_, _) => Container(
                width: 52,
                height: 52,
                color: AppTheme.surfaceElevated,
                child: const Icon(Icons.music_note, color: Colors.white54),
              ),
              errorWidget: (_, _, _) => Container(
                width: 52,
                height: 52,
                color: AppTheme.surfaceElevated,
                child: const Icon(Icons.music_note, color: Colors.white54),
              ),
            ),
          ),
        ],
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: isCurrent ? AppTheme.secondary : Colors.white,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12.5,
          color: Colors.white.withValues(alpha: 0.65),
        ),
      ),
      trailing:
          trailing ??
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(
                  isFavorite ? Icons.favorite : Icons.favorite_border,
                  color: isFavorite ? AppTheme.accentPink : Colors.white54,
                  size: 20,
                ),
                onPressed: () {
                  ref.read(favoritesProvider.notifier).toggle(track);
                },
              ),
              PopupMenuButton<String>(
                icon: const Icon(
                  Icons.more_vert,
                  color: Colors.white54,
                  size: 20,
                ),
                color: AppTheme.surfaceElevated,
                onSelected: (value) async {
                  if (value == 'queue') {
                    await ref.read(audioHandlerProvider).addToQueue(track);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Đã thêm "${track.title}" vào hàng đợi',
                          ),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  } else if (value == 'playlist') {
                    _showAddToPlaylistDialog(context, ref, track);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'queue',
                    child: Row(
                      children: [
                        Icon(Icons.queue_music, size: 18),
                        SizedBox(width: 10),
                        Text('Thêm vào hàng đợi'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'playlist',
                    child: Row(
                      children: [
                        Icon(Icons.playlist_add, size: 18),
                        SizedBox(width: 10),
                        Text('Thêm vào Playlist'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
    );
  }

  Color _rankColor(int rank) {
    return switch (rank) {
      1 => const Color(0xFFFFD700),
      2 => const Color(0xFFC0C0C0),
      3 => const Color(0xFFCD7F32),
      _ => Colors.white70,
    };
  }

  void _showAddToPlaylistDialog(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) {
    final playlistsAsync = ref.read(playlistsProvider);
    final userPlaylists = (playlistsAsync.valueOrNull ?? [])
        .where((p) => p.isUserCreated)
        .toList();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Thêm vào Playlist cá nhân',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                if (userPlaylists.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Bạn chưa tạo playlist nào. Hãy tạo playlist mới trong mục Thư viện!',
                      style: TextStyle(color: Colors.white70),
                    ),
                  )
                else
                  ...userPlaylists.map(
                    (pl) => ListTile(
                      leading: const Icon(Icons.queue_music),
                      title: Text(pl.name),
                      subtitle: Text('${pl.trackIds.length} bài hát'),
                      onTap: () async {
                        await ref
                            .read(playlistsProvider.notifier)
                            .addTrack(pl.id, track);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Đã thêm vào "${pl.name}"')),
                          );
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
