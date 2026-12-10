import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/playlist.dart';
import '../models/track.dart';
import '../utils/vietnamese_normalizer.dart';
import 'curated_catalog.dart';

class SmartSearchResult {
  final Track? topTrack;
  final List<Track> tracks;
  final List<String> artists;
  final List<Playlist> playlists;

  const SmartSearchResult({
    this.topTrack,
    this.tracks = const [],
    this.artists = const [],
    this.playlists = const [],
  });

  bool get isEmpty =>
      topTrack == null && tracks.isEmpty && artists.isEmpty && playlists.isEmpty;
}

class MusicRepository {
  final Dio _dio;
  final SharedPreferences _prefs;

  static const _favKey = 'soundwave_favorites_v1';
  static const _playlistsKey = 'soundwave_user_playlists_v1';
  static const _historyKey = 'soundwave_search_history_v1';
  static const _recentKey = 'soundwave_recent_tracks_v1';

  List<Track> _audiusCache = [];

  MusicRepository({
    required Dio dio,
    required SharedPreferences prefs,
  })  : _dio = dio,
        _prefs = prefs;

  /// Kết hợp kho nhạc Curated (luôn sẵn sàng) và Audius API (mở rộng kho nhạc Quốc tế).
  Future<List<Track>> getAllTracks({bool forceRefresh = false}) async {
    if (_audiusCache.isEmpty || forceRefresh) {
      await _fetchAudiusTrending();
    }
    final combined = <Track>[...CuratedCatalog.tracks, ..._audiusCache];
    return combined;
  }

  Future<void> _fetchAudiusTrending() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        'https://discoveryprovider.audius.co/v1/tracks/trending',
        queryParameters: {'app_name': 'SoundWaveFlutter', 'limit': 12},
      );
      final data = response.data?['data'] as List<dynamic>?;
      if (data == null) return;

      final parsed = <Track>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id']?.toString();
        final title = item['title']?.toString();
        final user = item['user'] as Map<String, dynamic>?;
        final artist = user?['name']?.toString() ?? 'Audius Artist';
        final artwork = item['artwork'] as Map<String, dynamic>?;
        final coverUrl = artwork?['480x480']?.toString() ??
            artwork?['150x150']?.toString() ??
            'https://picsum.photos/seed/$id/500/500';
        final durationSec = (item['duration'] as num?)?.toInt() ?? 180;

        if (id != null && title != null) {
          parsed.add(
            Track(
              id: 'audius_$id',
              title: title,
              artist: artist,
              album: 'Audius Discovery',
              coverUrl: coverUrl,
              audioUrl:
                  'https://discoveryprovider.audius.co/v1/tracks/$id/stream?app_name=SoundWaveFlutter',
              duration: Duration(seconds: durationSec),
              genre: _mapGenre(item['genre']?.toString()),
              moods: const [MoodType.happy, MoodType.focus],
              playCount: (item['play_count'] as num?)?.toInt() ?? 50000,
              isTrendingGlobal: true,
            ),
          );
        }
      }
      _audiusCache = parsed;
    } catch (_) {
      // Giữ nguyên Curated Catalog nếu thiết bị đang ngoại tuyến hoặc API bận
    }
  }

  MusicGenre _mapGenre(String? raw) {
    final g = (raw ?? '').toLowerCase();
    if (g.contains('electronic') || g.contains('edm') || g.contains('house')) {
      return MusicGenre.edm;
    }
    if (g.contains('hip-hop') || g.contains('rap')) return MusicGenre.rapHipHop;
    if (g.contains('lo-fi') || g.contains('ambient')) return MusicGenre.lofi;
    if (g.contains('indie') || g.contains('alternative')) return MusicGenre.indie;
    return MusicGenre.usUk;
  }

  Future<List<Track>> getTrendingVn() async {
    final all = await getAllTracks();
    return all.where((t) => t.isTrendingVn).toList();
  }

  Future<List<Track>> getTrendingGlobal() async {
    final all = await getAllTracks();
    return all.where((t) => t.isTrendingGlobal).toList();
  }

  Future<List<Track>> getViralSocial() async {
    final all = await getAllTracks();
    return all.where((t) => t.isViralSocial).toList();
  }

  Future<List<Track>> getByGenre(MusicGenre genre) async {
    final all = await getAllTracks();
    return all.where((t) => t.genre == genre).toList();
  }

  Future<List<Track>> getLofiTracks({String? category}) async {
    final all = await getAllTracks();
    return all
        .where((t) =>
            t.genre == MusicGenre.lofi &&
            (category == null || t.lofiCategory == category))
        .toList();
  }

  Future<List<Track>> generateMoodRadio(MoodType mood) async {
    final all = await getAllTracks();
    final matched = all.where((t) => t.moods.contains(mood)).toList();
    if (matched.isNotEmpty) return matched;
    return all.take(8).toList();
  }

  /// Tìm kiếm thông minh: hỗ trợ tiếng Việt không dấu & chịu lỗi gõ nhẹ.
  Future<SmartSearchResult> smartSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const SmartSearchResult();

    final allTracks = await getAllTracks();
    final scoredTracks = <({Track track, double score})>[];

    for (final track in allTracks) {
      final titleScore = VietnameseNormalizer.matchScore(trimmed, track.title);
      final artistScore = VietnameseNormalizer.matchScore(trimmed, track.artist);
      final combinedScore =
          VietnameseNormalizer.matchScore(trimmed, '${track.artist} ${track.title}');
      final best = [titleScore, artistScore, combinedScore]
          .reduce((a, b) => a > b ? a : b);

      if (best >= 0.35) {
        scoredTracks.add((track: track, score: best));
      }
    }

    scoredTracks.sort((a, b) => b.score.compareTo(a.score));
    final matchedTracks = scoredTracks.map((e) => e.track).toList();

    // Lọc nghệ sĩ khớp
    final artistSet = <String>{};
    for (final t in allTracks) {
      if (VietnameseNormalizer.matchScore(trimmed, t.artist) >= 0.45) {
        artistSet.add(t.artist);
      }
    }

    // Lọc playlist khớp
    final allPlaylists = await getAllPlaylists();
    final matchedPlaylists = allPlaylists
        .where(
          (p) =>
              VietnameseNormalizer.matchScore(trimmed, p.name) >= 0.4 ||
              VietnameseNormalizer.matchScore(trimmed, p.description) >= 0.4,
        )
        .toList();

    return SmartSearchResult(
      topTrack: matchedTracks.isNotEmpty ? matchedTracks.first : null,
      tracks: matchedTracks,
      artists: artistSet.toList(),
      playlists: matchedPlaylists,
    );
  }

  // ==================== LOCAL STORAGE ====================

  Set<String> getFavoriteIds() {
    return (_prefs.getStringList(_favKey) ?? []).toSet();
  }

  Future<Set<String>> toggleFavorite(String trackId) async {
    final current = getFavoriteIds();
    if (current.contains(trackId)) {
      current.remove(trackId);
    } else {
      current.add(trackId);
    }
    await _prefs.setStringList(_favKey, current.toList());
    return current;
  }

  List<String> getSearchHistory() {
    return _prefs.getStringList(_historyKey) ?? [];
  }

  Future<List<String>> addSearchHistory(String query) async {
    final q = query.trim();
    if (q.isEmpty) return getSearchHistory();
    final list = getSearchHistory().where((e) => e != q).toList();
    list.insert(0, q);
    if (list.length > 12) list.removeLast();
    await _prefs.setStringList(_historyKey, list);
    return list;
  }

  Future<List<String>> removeSearchHistory(String query) async {
    final list = getSearchHistory().where((e) => e != query).toList();
    await _prefs.setStringList(_historyKey, list);
    return list;
  }

  Future<void> clearSearchHistory() async {
    await _prefs.remove(_historyKey);
  }

  List<String> getRecentTrackIds() {
    return _prefs.getStringList(_recentKey) ?? [];
  }

  Future<List<String>> addRecentTrack(String trackId) async {
    final list = getRecentTrackIds().where((e) => e != trackId).toList();
    list.insert(0, trackId);
    if (list.length > 20) list.removeLast();
    await _prefs.setStringList(_recentKey, list);
    return list;
  }

  Future<List<Playlist>> getAllPlaylists() async {
    final raw = _prefs.getString(_playlistsKey);
    final userPlaylists = <Playlist>[];
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw) as List<dynamic>;
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          userPlaylists.add(Playlist.fromJson(item));
        }
      }
    }
    return [...userPlaylists, ...CuratedCatalog.defaultPlaylists];
  }

  Future<Playlist> createPlaylist(String name, {String description = ''}) async {
    final raw = _prefs.getString(_playlistsKey);
    final userPlaylists = <Playlist>[];
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw) as List<dynamic>;
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          userPlaylists.add(Playlist.fromJson(item));
        }
      }
    }

    final created = Playlist(
      id: 'user_pl_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      description: description.trim(),
      coverUrl:
          'https://picsum.photos/seed/${DateTime.now().millisecondsSinceEpoch}/500/500',
      trackIds: const [],
      isUserCreated: true,
    );

    userPlaylists.insert(0, created);
    await _prefs.setString(
      _playlistsKey,
      jsonEncode(userPlaylists.map((p) => p.toJson()).toList()),
    );
    return created;
  }

  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    final raw = _prefs.getString(_playlistsKey);
    if (raw == null || raw.isEmpty) return;
    final decoded = jsonDecode(raw) as List<dynamic>;
    final userPlaylists = decoded
        .whereType<Map<String, dynamic>>()
        .map(Playlist.fromJson)
        .toList();

    final idx = userPlaylists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;

    final target = userPlaylists[idx];
    if (!target.trackIds.contains(trackId)) {
      userPlaylists[idx] = target.copyWith(
        trackIds: [...target.trackIds, trackId],
      );
      await _prefs.setString(
        _playlistsKey,
        jsonEncode(userPlaylists.map((p) => p.toJson()).toList()),
      );
    }
  }
}

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('SharedPreferences must be overridden in main()');
});

final dioProvider = Provider<Dio>((ref) {
  return Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
    ),
  );
});

final musicRepositoryProvider = Provider<MusicRepository>((ref) {
  return MusicRepository(
    dio: ref.watch(dioProvider),
    prefs: ref.watch(sharedPreferencesProvider),
  );
});
