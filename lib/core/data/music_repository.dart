import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/playlist.dart';
import '../models/resolved_audio.dart';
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
  final Map<String, Map<String, int>> nextPages;
  final bool hasSourceErrors;

  bool get hasMore => nextPages.values.any((pages) => pages.isNotEmpty);

  const SmartSearchResult({
    this.topTrack,
    this.tracks = const [],
    this.artists = const [],
    this.playlists = const [],
    this.nextPages = const {},
    this.hasSourceErrors = false,
  });

  bool get isEmpty =>
      topTrack == null &&
      tracks.isEmpty &&
      artists.isEmpty &&
      playlists.isEmpty;
}

class MusicRepository {
  final RemoteMusicService _remote;
  final SharedPreferences _prefs;

  static const _favKey = 'soundwave_favorites_v1';
  static const _playlistsKey = 'soundwave_user_playlists_v1';
  static const _historyKey = 'soundwave_search_history_v1';
  static const _recentKey = 'soundwave_recent_tracks_v1';
  static const _savedTracksKey = 'soundwave_saved_tracks_v1';

  late final FullAudioResolver _fullAudioResolver;
  late final Map<String, Track> _savedTracks = _loadSavedTracks();

  List<Track> _liveCatalogCache = [];
  final Map<String, List<Track>> _countryCache = {};

  MusicRepository({required Dio dio, required SharedPreferences prefs})
    : _remote = RemoteMusicService(dio),
      _prefs = prefs {
    _fullAudioResolver = FullAudioResolver(dio, _remote);
  }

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

  Future<ResolvedAudio?> resolveAudio(
    Track track, {
    required bool fullOnly,
    Uri? rejectedUrl,
  }) => _fullAudioResolver.resolve(
    track,
    fullOnly: fullOnly,
    rejectedUrl: rejectedUrl,
  );

  Future<Uri?> findPreview(Track track) => _remote.findPreview(track);

  SmartSearchResult localSearch(String query) {
    final tracks = _rankTracks(query, getKnownTracks());
    return _searchResult(tracks, _matchingPlaylists(query));
  }

  Future<SmartSearchResult> smartSearch(
    String query, {
    SmartSearchResult? previous,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const SmartSearchResult();

    final normalized = VietnameseNormalizer.normalize(trimmed);
    final queries =
        previous?.nextPages.keys.toList() ??
        [
          trimmed,
          if (normalized.isNotEmpty && normalized != trimmed.toLowerCase())
            normalized,
        ];
    final pages = await Future.wait(
      queries.map((term) {
        return _remote.searchAnySong(
          term,
          pages: previous?.nextPages[term],
          cancelToken: cancelToken,
        );
      }),
    );

    final online = pages.expand((page) => page.tracks).toList();
    final tracks = previous == null
        ? _rankTracks(trimmed, [
            ...online,
            ...getKnownTracks(),
          ], onlineIds: online.map((track) => track.id).toSet())
        : _deduplicate([
            ...previous.tracks,
            ..._rankTracks(
              trimmed,
              online,
              onlineIds: online.map((track) => track.id).toSet(),
            ),
          ]);

    return _searchResult(
      tracks,
      previous?.playlists ?? _matchingPlaylists(trimmed),
      nextPages: {
        for (var i = 0; i < queries.length; i++)
          if (pages[i].nextPages.isNotEmpty) queries[i]: pages[i].nextPages,
      },
      hasSourceErrors: pages.any((page) => page.hasErrors),
    );
  }

  List<Track> _deduplicate(Iterable<Track> tracks) {
    final byRecording = <(String, String), Track>{};
    for (final track in tracks) {
      final key = (
        VietnameseNormalizer.normalize(track.title),
        VietnameseNormalizer.normalize(track.artist),
      );
      final old = byRecording[key];
      if (old == null) {
        byRecording[key] = track;
        continue;
      }
      final (primary, other) = old.needsFullAudio && !track.needsFullAudio
          ? (track, old)
          : (old, track);
      final otherHasBetterCover =
          primary.coverUrl.isEmpty ||
          (!primary.coverUrl.contains('600x600bb') &&
              other.coverUrl.contains('600x600bb'));
      byRecording[key] = primary.copyWith(
        coverUrl: otherHasBetterCover ? other.coverUrl : primary.coverUrl,
        previewUrl: (primary.previewUri ?? other.previewUri)?.toString(),
        duration: primary.duration == Duration.zero ? other.duration : null,
      );
    }
    return byRecording.values.toList();
  }

  List<Track> _rankTracks(
    String query,
    Iterable<Track> tracks, {
    Set<String> onlineIds = const {},
  }) {
    final scored = <({Track track, double score, int order})>[];
    var order = 0;
    final normalizedQuery = VietnameseNormalizer.normalize(query);
    for (final track in _deduplicate(tracks)) {
      final scores = [
        VietnameseNormalizer.matchScore(query, track.title),
        VietnameseNormalizer.matchScore(query, track.artist),
        VietnameseNormalizer.matchScore(
          query,
          '${track.artist} ${track.title}',
        ),
        if (onlineIds.contains(track.id)) 0.35,
      ];
      final score = switch ((
        normalizedQuery == VietnameseNormalizer.normalize(track.title),
        normalizedQuery == VietnameseNormalizer.normalize(track.artist),
      )) {
        (true, _) => 2.0,
        (_, true) => 1.5,
        _ => scores.reduce((a, b) => a > b ? a : b),
      };
      if (score >= 0.35) {
        scored.add((track: track, score: score, order: order++));
      }
    }
    scored.sort((a, b) {
      final relevance = b.score.compareTo(a.score);
      if (relevance != 0) return relevance;
      if (a.track.needsFullAudio != b.track.needsFullAudio) {
        return a.track.needsFullAudio ? 1 : -1;
      }
      return a.order.compareTo(b.order);
    });
    return scored.map((entry) => entry.track).toList();
  }

  List<Playlist> _matchingPlaylists(String query) {
    return _readPlaylists()
        .where(
          (playlist) =>
              VietnameseNormalizer.matchScore(query, playlist.name) >= 0.4 ||
              VietnameseNormalizer.matchScore(query, playlist.description) >=
                  0.4,
        )
        .toList();
  }

  SmartSearchResult _searchResult(
    List<Track> tracks,
    List<Playlist> playlists, {
    Map<String, Map<String, int>> nextPages = const {},
    bool hasSourceErrors = false,
  }) {
    return SmartSearchResult(
      topTrack: tracks.firstOrNull,
      tracks: tracks,
      artists: tracks.map((track) => track.artist).toSet().take(10).toList(),
      playlists: playlists,
      nextPages: nextPages,
      hasSourceErrors: hasSourceErrors,
    );
  }

  List<Track> getKnownTracks() {
    return {
      ..._savedTracks,
      for (final track in _liveCatalogCache) track.id: track,
      for (final track in CuratedCatalog.tracks) track.id: track,
    }.values.toList();
  }

  Future<void> rememberTrack(Track track) async {
    final preview = track.previewUri ?? _savedTracks[track.id]?.previewUri;
    _savedTracks[track.id] = track.copyWith(previewUrl: preview?.toString());
    final storedIds = {
      ...getFavoriteIds(),
      ...getRecentTrackIds(),
      ..._readPlaylists().expand((playlist) => playlist.trackIds),
      track.id,
    };
    _savedTracks.removeWhere((id, _) => !storedIds.contains(id));
    await _prefs.setString(
      _savedTracksKey,
      jsonEncode(_savedTracks.values.map((track) => track.toJson()).toList()),
    );
  }

  Map<String, Track> _loadSavedTracks() {
    final data = _prefs.getString(_savedTracksKey);
    if (data == null) return {};
    return {
      for (final track
          in (jsonDecode(data) as List).cast<Map<String, dynamic>>().map(
            Track.fromJson,
          ))
        track.id: track,
    };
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

  Future<List<Playlist>> getAllPlaylists() async => _readPlaylists();

  List<Playlist> _readPlaylists() {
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

  Future<Playlist> createPlaylist(
    String name, {
    String description = '',
  }) async {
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
