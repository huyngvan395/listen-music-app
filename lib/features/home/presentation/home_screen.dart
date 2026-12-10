import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/player_providers.dart';
import '../../../core/data/remote_music_service.dart';
import '../../../core/models/track.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/dynamic_palette_provider.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/track_tile.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  MusicGenre? _selectedGenre;
  String _selectedCountry = 'vn';

  @override
  Widget build(BuildContext context) {
    final catalogAsync = ref.watch(catalogProvider);
    final palette =
        ref.watch(dynamicPaletteProvider).valueOrNull ??
        DynamicPaletteColors.fallback;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            palette.backgroundTop.withValues(alpha: 0.65),
            AppTheme.background,
            AppTheme.background,
          ],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/logo/music-app-logo.png',
                  width: 30,
                  height: 30,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 10),
              const Text('SoundWave'),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Làm mới bảng xếp hạng',
              onPressed: () => ref.read(catalogProvider.notifier).refresh(),
            ),
          ],
        ),
        body: catalogAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Không thể tải dữ liệu: $e')),
          data: (tracks) {
            final genres = [
              MusicGenre.vPop,
              MusicGenre.usUk,
              MusicGenre.kPop,
              MusicGenre.indie,
              MusicGenre.ballad,
              MusicGenre.rapHipHop,
              MusicGenre.edm,
            ];

            final trendingVn = tracks.where((t) => t.isTrendingVn).toList();
            final trendingGlobal =
                tracks.where((t) => t.isTrendingGlobal).toList();
            final viralSocial = tracks.where((t) => t.isViralSocial).toList();
            final filteredTracks = _selectedGenre == null
                ? tracks
                : tracks.where((t) => t.genre == _selectedGenre).toList();

            return RefreshIndicator(
              onRefresh: () => ref.read(catalogProvider.notifier).refresh(),
              child: ListView(
                padding: const EdgeInsets.only(bottom: 130),
                children: [
                  // Thể loại nhạc
                  SizedBox(
                    height: 46,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: const Text('Tất cả'),
                            selected: _selectedGenre == null,
                            onSelected: (_) =>
                                setState(() => _selectedGenre = null),
                          ),
                        ),
                        ...genres.map(
                          (g) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(g.label),
                              selected: _selectedGenre == g,
                              onSelected: (_) =>
                                  setState(() => _selectedGenre = g),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Nếu đang lọc theo thể loại cụ thể
                  if (_selectedGenre != null) ...[
                    _SectionHeader(
                      title: 'Thể loại ${_selectedGenre!.label}',
                      actionText: 'Phát tất cả',
                      onAction: () => ref
                          .read(audioHandlerProvider)
                          .setQueueAndPlay(filteredTracks),
                    ),
                    ...filteredTracks.map(
                      (t) => TrackTile(
                        track: t,
                        onTap: () => ref
                            .read(audioHandlerProvider)
                            .setQueueAndPlay(
                              filteredTracks,
                              initialIndex: filteredTracks.indexOf(t),
                            ),
                      ),
                    ),
                  ] else ...[
                    // Mood Radio
                    const _SectionHeader(title: 'Mood Radio • Nghe theo tâm trạng'),
                    SizedBox(
                      height: 108,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: MoodType.values.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) {
                          final mood = MoodType.values[index];
                          return _MoodRadioCard(
                            mood: mood,
                            onTap: () async {
                              final moodTracks = tracks
                                  .where((t) => t.moods.contains(mood))
                                  .toList();
                              final queue = moodTracks.isNotEmpty
                                  ? moodTracks
                                  : tracks.take(6).toList();
                              await ref
                                  .read(audioHandlerProvider)
                                  .setQueueAndPlay(queue);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Đang phát Radio: ${mood.label} (${queue.length} bài)',
                                    ),
                                  ),
                                );
                              }
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 22),

                    // BXH Theo Quốc Gia (Dữ liệu thật từ Apple Music / iTunes RSS)
                    const _SectionHeader(title: 'Bảng xếp hạng theo Quốc gia'),
                    SizedBox(
                      height: 44,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: RemoteMusicService.supportedCountries.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final c = RemoteMusicService.supportedCountries[idx];
                          final selected = _selectedCountry == c.code;
                          return ChoiceChip(
                            label: Text('${c.flag} ${c.name}'),
                            selected: selected,
                            onSelected: (_) =>
                                setState(() => _selectedCountry = c.code),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    _CountryChartSection(countryCode: _selectedCountry),
                    const SizedBox(height: 22),

                    // Top Trending Việt Nam (Thẻ xếp hạng 1, 2, 3 nổi bật)
                    _SectionHeader(
                      title: 'Top Trending Việt Nam',
                      actionText: 'Phát BXH',
                      onAction: () => ref
                          .read(audioHandlerProvider)
                          .setQueueAndPlay(trendingVn),
                    ),
                    SizedBox(
                      height: 196,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: trendingVn.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) {
                          final track = trendingVn[index];
                          return _RankingHighlightCard(
                            track: track,
                            rank: index + 1,
                            onTap: () => ref
                                .read(audioHandlerProvider)
                                .setQueueAndPlay(trendingVn, initialIndex: index),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 22),

                    // Top Toàn cầu
                    _SectionHeader(
                      title: 'Top Toàn cầu',
                      actionText: 'Phát tất cả',
                      onAction: () => ref
                          .read(audioHandlerProvider)
                          .setQueueAndPlay(trendingGlobal),
                    ),
                    ...trendingGlobal.take(4).toList().asMap().entries.map(
                          (entry) => TrackTile(
                            track: entry.value,
                            rank: entry.key + 1,
                            onTap: () => ref
                                .read(audioHandlerProvider)
                                .setQueueAndPlay(
                                  trendingGlobal,
                                  initialIndex: entry.key,
                                ),
                          ),
                        ),
                    const SizedBox(height: 20),

                    // Nhạc Viral mạng xã hội
                    _SectionHeader(
                      title: 'Nhạc Viral mạng xã hội',
                      actionText: 'Phát tất cả',
                      onAction: () => ref
                          .read(audioHandlerProvider)
                          .setQueueAndPlay(viralSocial),
                    ),
                    SizedBox(
                      height: 174,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: viralSocial.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) {
                          final track = viralSocial[index];
                          return _CompactAlbumCard(
                            track: track,
                            onTap: () => ref
                                .read(audioHandlerProvider)
                                .setQueueAndPlay(
                                  viralSocial,
                                  initialIndex: index,
                                ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Gợi ý hôm nay
                    const _SectionHeader(title: 'Gợi ý hôm nay'),
                    ...tracks.take(6).map(
                          (track) => TrackTile(
                            track: track,
                            onTap: () => ref
                                .read(audioHandlerProvider)
                                .setQueueAndPlay(
                                  tracks,
                                  initialIndex: tracks.indexOf(track),
                                ),
                          ),
                        ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String? actionText;
  final VoidCallback? onAction;

  const _SectionHeader({
    required this.title,
    this.actionText,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ),
          if (actionText != null && onAction != null)
            TextButton(
              onPressed: onAction,
              child: Text(actionText!),
            ),
        ],
      ),
    );
  }
}

class _MoodRadioCard extends StatelessWidget {
  final MoodType mood;
  final VoidCallback onTap;

  const _MoodRadioCard({required this.mood, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = switch (mood) {
      MoodType.happy => [const Color(0xFFF59E0B), const Color(0xFFEF4444)],
      MoodType.focus => [const Color(0xFF06B6D4), const Color(0xFF3B82F6)],
      MoodType.reflective => [const Color(0xFF8B5CF6), const Color(0xFF6366F1)],
      MoodType.workout => [const Color(0xFF10B981), const Color(0xFF059669)],
      MoodType.sleep => [const Color(0xFF312E81), const Color(0xFF1E1B4B)],
    };

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 156,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            colors: colors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  mood.label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: Colors.white,
                  ),
                ),
                const Icon(Icons.radio, color: Colors.white, size: 18),
              ],
            ),
            Text(
              mood.subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RankingHighlightCard extends StatelessWidget {
  final Track track;
  final int rank;
  final VoidCallback onTap;

  const _RankingHighlightCard({
    required this.track,
    required this.rank,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final badgeColor = switch (rank) {
      1 => const Color(0xFFFFD700),
      2 => const Color(0xFFE2E8F0),
      3 => const Color(0xFFFB923C),
      _ => Colors.white70,
    };

    return GestureDetector(
      onTap: onTap,
      child: GlassContainer(
        borderRadius: BorderRadius.circular(16),
        padding: const EdgeInsets.all(10),
        child: SizedBox(
          width: 138,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: CachedNetworkImage(
                      imageUrl: track.coverUrl,
                      width: 138,
                      height: 120,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: badgeColor, width: 1.2),
                      ),
                      child: Text(
                        '#$rank',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 13,
                          color: badgeColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
              Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.white60,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactAlbumCard extends StatelessWidget {
  final Track track;
  final VoidCallback onTap;

  const _CompactAlbumCard({required this.track, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 128,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: CachedNetworkImage(
                imageUrl: track.coverUrl,
                width: 128,
                height: 124,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: Colors.white60),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountryChartSection extends ConsumerWidget {
  final String countryCode;

  const _CountryChartSection({required this.countryCode});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chartAsync = ref.watch(countryChartProvider(countryCode));

    return chartAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'Không thể tải bảng xếp hạng quốc gia lúc này.',
          style: TextStyle(color: Colors.white60),
        ),
      ),
      data: (tracks) {
        if (tracks.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Chưa có dữ liệu bảng xếp hạng cho quốc gia này.',
              style: TextStyle(color: Colors.white60),
            ),
          );
        }
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Top ${tracks.length} thịnh hành (${countryCode.toUpperCase()})',
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: Colors.white70,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        ref.read(audioHandlerProvider).setQueueAndPlay(tracks),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Phát BXH'),
                  ),
                ],
              ),
            ),
            ...tracks.take(5).toList().asMap().entries.map(
                  (entry) => TrackTile(
                    track: entry.value,
                    rank: entry.key + 1,
                    onTap: () => ref
                        .read(audioHandlerProvider)
                        .setQueueAndPlay(tracks, initialIndex: entry.key),
                  ),
                ),
          ],
        );
      },
    );
  }
}
