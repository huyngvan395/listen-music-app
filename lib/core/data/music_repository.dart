import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/playlist.dart';
import '../models/track.dart';
import '../utils/vietnamese_normalizer.dart';
import 'curated_catalog.dart';
import 'full_audio_resolver.dart';
import 'remote_music_service.dart';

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
  final RemoteMusicService _remote;
  final SharedPreferences _prefs;

  static const _favKey = 'soundwave_favorites_v1';
  static const _playlistsKey = 'soundwave_user_playlists_v1';
  static const _historyKey = 'soundwave_search_history_v1';
  static const _recentKey = 'soundwave_recent_tracks_v1';

  List<Track> _liveCatalogCache = [];
  final Map<String, List<Track>> _countryCache = {};

  MusicRepository({
    required Dio dio,
    required SharedPreferences prefs,
  })  : _remote = RemoteMusicService(dio),
        _prefs = prefs;

  /// Fetch toàn bộ nhạc THẬT thịnh hành & theo từng quốc gia (VN, US, KR, JP, GB, Global).
  /// Chỉ fallback về CuratedCatalog nếu thiết bị hoàn toàn mất mạng.
  Future<List<Track>> getAllTracks({bool forceRefresh = false}) async {
    if (_liveCatalogCache.isNotEmpty && !forceRefresh) {
      return _liveCatalogCache;
    }

    final results = await Future.wait([
      _remote.fetchCountryTopTracks('vn', limit: 25),
      _remote.fetchCountryTopTracks('us', limit: 20),
      _remote.fetchCountryTopTracks('kr', limit: 20),
      _remote.fetchCountryTopTracks('jp', limit: 15),
      _remote.fetchCountryTopTracks('gb', limit: 15),
      _remote.fetchAudiusTrending(limit: 20),
      _remote.fetchAudiusTrending(genre: 'Lo-Fi', limit: 15),
      _remote.fetchDeezerGlobalChart(limit: 20),
    ]);

    _countryCache['vn'] = results[0];
    _countryCache['us'] = results[1];
    _countryCache['kr'] = results[2];
    _countryCache['jp'] = results[3];
    _countryCache['gb'] = results[4];

    final combined = <Track>[];
    final seenIds = <String>{};
    for (final list in results) {
      for (final track in list) {
        if (seenIds.add(track.id)) {
          combined.add(track);
        }
      }
    }

    if (combined.isNotEmpty) {
      _liveCatalogCache = combined;
      return _liveCatalogCache;
    }

    // Fallback ngoại tuyến
    return CuratedCatalog.tracks;
  }

  /// Lấy BXH theo mã quốc gia ('vn', 'us', 'kr', 'jp', 'gb').
  Future<List<Track>> getCountryChart(
    String countryCode, {
    bool forceRefresh = false,
  }) async {
    final code = countryCode.toLowerCase();
    if (!forceRefresh && (_countryCache[code]?.isNotEmpty ?? false)) {
      return _countryCache[code]!;
    }
    final tracks = await _remote.fetchCountryTopTracks(code, limit: 25);
    if (tracks.isNotEmpty) {
      _countryCache[code] = tracks;
      return tracks;
    }
    return const [];
  }

  Future<List<Track>> getTrendingVn() async {
    final vn = await getCountryChart('vn');
    if (vn.isNotEmpty) return vn;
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
    final lofi = all.where((t) => t.genre == MusicGenre.lofi).toList();
    if (lofi.isNotEmpty) return lofi;
    return CuratedCatalog.tracks
        .where((t) => t.genre == MusicGenre.lofi)
        .toList();
  }

  Future<List<Track>> generateMoodRadio(MoodType mood) async {
    final all = await getAllTracks();
    final matched = all.where((t) => t.moods.contains(mood)).toList();
    if (matched.isNotEmpty) return matched;
    return all.take(10).toList();
  }

  Future<String?> fetchLyricsForTrack(Track track) async {
    if (track.lrcLyrics != null && track.lrcLyrics!.trim().isNotEmpty) {
      return track.lrcLyrics;
    }
    return _remote.fetchSyncedLyrics(track.title, track.artist);
  }

  Future<String?> resolveFullAudioUrl(Track track) async {
    if (!track.isPreviewOnly) return track.audioUrl;
    final ytUrl = await FullAudioResolver.instance.resolveFullAudioUrl(
      track.title,
      track.artist,
    );
    if (ytUrl != null && ytUrl.isNotEmpty) return ytUrl;
    return _remote.resolveFullAudioUrl(track);
  }

  /// Tìm kiếm BẤT KỲ bài hát nào theo thời gian thực từ iTunes, Audius & Deezer,
  /// kết hợp xếp hạng thông minh hỗ trợ tiếng Việt không dấu & chịu lỗi gõ nhẹ.
  Future<SmartSearchResult> smartSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const SmartSearchResult();

    // 1. Gọi API tìm kiếm trực tuyến song song (cả bản gốc & bản chuẩn hóa không dấu nếu khác)
    final normalized = VietnameseNormalizer.normalize(trimmed);
    final remoteFuture = _remote.searchAnySong(trimmed);
    final normalizedFuture = (normalized.isNotEmpty && normalized != trimmed.toLowerCase())
        ? _remote.searchAnySong(normalized)
        : Future.value(<Track>[]);

    final localTracks = _liveCatalogCache.isNotEmpty
        ? _liveCatalogCache
        : CuratedCatalog.tracks;

    final fetched = await Future.wait([remoteFuture, normalizedFuture]);
    final mergedPool = <Track>[...fetched[0], ...fetched[1], ...localTracks];

    // Khử trùng lặp theo id hoặc title+artist
    final deduped = <Track>[];
    final seen = <String>{};
    for (final t in mergedPool) {
      final key =
          '${VietnameseNormalizer.normalize(t.title)}__${VietnameseNormalizer.normalize(t.artist)}';
      if (seen.add(key)) {
        deduped.add(t);
      }
    }

    // Chấm điểm mức độ liên quan (ưu tiên kết quả khớp tiếng Việt không dấu & API)
    final scoredTracks = <({Track track, double score})>[];
    for (final track in deduped) {
      final titleScore = VietnameseNormalizer.matchScore(trimmed, track.title);
      final artistScore = VietnameseNormalizer.matchScore(trimmed, track.artist);
      final combinedScore = VietnameseNormalizer.matchScore(
        trimmed,
        '${track.artist} ${track.title}',
      );
      var best = [titleScore, artistScore, combinedScore]
          .reduce((a, b) => a > b ? a : b);

      // Giữ lại các kết quả trả về trực tiếp từ API tìm kiếm dù tên có ký tự đặc biệt
      final isFromRemoteSearch = fetched[0].contains(track) || fetched[1].contains(track);
      if (isFromRemoteSearch && best < 0.4) {
        best = 0.45;
      }

      if (best >= 0.35) {
        scoredTracks.add((track: track, score: best));
      }
    }

    scoredTracks.sort((a, b) => b.score.compareTo(a.score));
    final matchedTracks = scoredTracks.map((e) => e.track).toList();

    final artistSet = <String>{};
    for (final t in matchedTracks) {
      artistSet.add(t.artist);
    }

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
      artists: artistSet.take(10).toList(),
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
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 12),
    ),
  );
});

final musicRepositoryProvider = Provider<MusicRepository>((ref) {
  return MusicRepository(
    dio: ref.watch(dioProvider),
    prefs: ref.watch(sharedPreferencesProvider),
  );
});
