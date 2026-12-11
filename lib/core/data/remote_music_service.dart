import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/track.dart';
import '../utils/vietnamese_normalizer.dart';

class CountryChartInfo {
  final String code;
  final String name;
  final String flag;

  const CountryChartInfo({
    required this.code,
    required this.name,
    required this.flag,
  });
}

typedef RemoteSearchPage = ({
  List<Track> tracks,
  Map<String, int> nextPages,
  bool hasErrors,
});

typedef _SourcePage = ({List<Track> tracks, bool hasMore});

class RemoteMusicService {
  final Dio _dio;
  static const _audiusBase = 'https://api.audius.co/v1';
  static const _searchLimit = 25;

  static const List<CountryChartInfo> supportedCountries = [
    CountryChartInfo(code: 'vn', name: 'Việt Nam', flag: '🇻🇳'),
    CountryChartInfo(code: 'us', name: 'Mỹ (US-UK)', flag: '🇺🇸'),
    CountryChartInfo(code: 'kr', name: 'Hàn Quốc (K-Pop)', flag: '🇰🇷'),
    CountryChartInfo(code: 'jp', name: 'Nhật Bản (J-Pop)', flag: '🇯🇵'),
    CountryChartInfo(code: 'gb', name: 'Anh (UK)', flag: '🇬🇧'),
  ];

  RemoteMusicService(this._dio);

  Future<List<Track>> fetchCountryTopTracks(
    String countryCode, {
    int limit = 25,
  }) async {
    final code = countryCode.toLowerCase();
    try {
      final url =
          'https://itunes.apple.com/$code/rss/topsongs/limit=$limit/json';
      final res = await _dio.get<dynamic>(url);
      final data = _asMap(res.data);
      final feed = data?['feed'] as Map<String, dynamic>?;
      final entries = feed?['entry'] as List<dynamic>?;
      if (entries == null || entries.isEmpty) return [];

      final parsed = <Track>[];
      for (int i = 0; i < entries.length; i++) {
        final entry = entries[i];
        if (entry is! Map<String, dynamic>) continue;

        final idObj = entry['id'] as Map<String, dynamic>?;
        final idAttr = idObj?['attributes'] as Map<String, dynamic>?;
        final trackId = idAttr?['im:id']?.toString() ?? '${code}_$i';

        final titleObj = entry['im:name'] as Map<String, dynamic>?;
        final title = titleObj?['label']?.toString() ?? 'Unknown';

        final artistObj = entry['im:artist'] as Map<String, dynamic>?;
        final artist = artistObj?['label']?.toString() ?? 'Unknown Artist';

        final collectionObj = entry['im:collection'] as Map<String, dynamic>?;
        final collName = collectionObj?['im:name'] as Map<String, dynamic>?;
        final album = collName?['label']?.toString() ?? 'Single';

        final images = entry['im:image'] as List<dynamic>? ?? [];
        String coverUrl = '';
        if (images.isNotEmpty) {
          final lastImg = images.last as Map<String, dynamic>?;
          coverUrl = (lastImg?['label']?.toString() ?? '').replaceAll(
            '170x170bb',
            '600x600bb',
          );
        }

        final catObj = entry['category'] as Map<String, dynamic>?;
        final catAttr = catObj?['attributes'] as Map<String, dynamic>?;
        final rawGenre = catAttr?['label']?.toString();

        parsed.add(
          Track(
            id: 'itunes_${code}_$trackId',
            title: title,
            artist: artist,
            album: album,
            coverUrl: coverUrl,
            audioUrl: '',
            duration: Duration.zero,
            genre: _mapGenre(rawGenre, countryCode: code),
            moods: _inferMoods(rawGenre),
            playCount: (limit - i) * 100000,
            isTrendingVn: code == 'vn',
            isTrendingGlobal: code == 'us' || code == 'gb',
            isViralSocial: i < 10,
            countryCode: code.toUpperCase(),
            source: 'iTunes',
          ),
        );
      }
      return parsed;
    } catch (_) {
      return [];
    }
  }

  /// Lấy nhạc thịnh hành toàn cầu trọn bài từ Audius Discovery API.
  Future<List<Track>> fetchAudiusTrending({
    String? genre,
    int limit = 25,
  }) async {
    try {
      final queryParams = <String, dynamic>{
        'app_name': 'SoundWaveFlutter',
        'limit': limit,
      };
      if (genre != null && genre.isNotEmpty) {
        queryParams['genre'] = genre;
      }

      final res = await _dio.get<dynamic>(
        '$_audiusBase/tracks/trending',
        queryParameters: queryParams,
      );
      final map = _asMap(res.data);
      final list = map?['data'] as List<dynamic>?;
      if (list == null) return [];

      return _parseAudiusList(list, isTrending: true);
    } catch (_) {
      return [];
    }
  }

  /// Lấy BXH Toàn cầu từ Deezer Public Chart API.
  Future<List<Track>> fetchDeezerGlobalChart({int limit = 25}) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://api.deezer.com/chart/0/tracks',
        queryParameters: {'limit': limit},
      );
      final map = _asMap(res.data);
      final list = map?['data'] as List<dynamic>?;
      if (list == null) return [];

      return _parseDeezerList(list, isTrendingGlobal: true);
    } catch (_) {
      return [];
    }
  }

  Future<RemoteSearchPage> searchAnySong(
    String query, {
    Map<String, int>? pages,
    CancelToken? cancelToken,
  }) async {
    final requests =
        pages ?? {'audius': 0, 'saavn': 0, 'deezer': 0, 'vn': 0, 'us': 0};
    final results = await Future.wait(
      requests.entries.map((entry) async {
        final source = entry.key;
        final page = entry.value;
        try {
          final result = await (switch (source) {
            'audius' => _searchAudius(
              query,
              page: page,
              cancelToken: cancelToken,
            ),
            'saavn' => _searchJioSaavn(
              query,
              page: page,
              cancelToken: cancelToken,
            ),
            'deezer' => _searchDeezer(
              query,
              page: page,
              cancelToken: cancelToken,
            ),
            _ => _searchItunes(
              query,
              country: source,
              cancelToken: cancelToken,
            ),
          });
          return (source: source, page: page, result: result);
        } catch (_) {
          if (cancelToken?.isCancelled ?? false) {
            throw cancelToken!.cancelError!;
          }
          return (source: source, page: page, result: null);
        }
      }),
    );

    final tracks = <Track>[];
    final nextPages = <String, int>{};
    var hasErrors = false;
    for (final entry in results) {
      final result = entry.result;
      if (result == null) {
        hasErrors = true;
        nextPages[entry.source] = entry.page;
        continue;
      }
      tracks.addAll(result.tracks);
      if (result.hasMore) nextPages[entry.source] = entry.page + 1;
    }
    if (pages == null) {
      nextPages.addAll({'gb': 0, 'kr': 0, 'jp': 0});
    }
    return (tracks: tracks, nextPages: nextPages, hasErrors: hasErrors);
  }

  Future<List<Track>> findFullTracks(Track track) async {
    final query = '${track.title} ${track.artist}';
    final sources = await Future.wait([
      _searchAudius(
        query,
        limit: 10,
      ).then((page) => page.tracks).catchError((Object _) => <Track>[]),
      _searchJioSaavn(
        query,
        limit: 10,
      ).then((page) => page.tracks).catchError((Object _) => <Track>[]),
    ]);
    final title = VietnameseNormalizer.normalize(track.title);
    final artist = VietnameseNormalizer.normalize(track.artist);
    return [
      for (final candidate in sources.expand((tracks) => tracks))
        if (title.isNotEmpty &&
            artist.isNotEmpty &&
            VietnameseNormalizer.normalize(candidate.title) == title &&
            VietnameseNormalizer.normalize(candidate.artist) == artist &&
            track.matchesDuration(candidate.duration))
          candidate,
    ];
  }

  Future<_SourcePage> _searchJioSaavn(
    String query, {
    int page = 0,
    int limit = _searchLimit,
    CancelToken? cancelToken,
  }) async {
    final res = await _dio.get<dynamic>(
      'https://saavn.sumit.co/api/search/songs',
      queryParameters: {'query': query, 'page': page, 'limit': limit},
      cancelToken: cancelToken,
    );
    final map = _asMap(res.data);
    final data = map?['data'] as Map<String, dynamic>?;
    final results = data?['results'] as List<dynamic>?;
    if (results == null) throw const FormatException('JioSaavn search');

    final tracks = <Track>[];
    for (final item in results) {
      if (item is! Map<String, dynamic>) continue;
      final id = item['id']?.toString();
      final name = item['name']?.toString();
      final durationSec = (item['duration'] as num?)?.toInt() ?? 0;
      if (id == null || name == null) continue;

      final downloadUrls = item['downloadUrl'] as List<dynamic>? ?? [];
      String audioUrl = '';
      for (final d in downloadUrls.reversed) {
        if (d is Map<String, dynamic> && d['url'] != null) {
          audioUrl = d['url'].toString();
          break;
        }
      }
      if (audioUrl.isEmpty) continue;

      final images = item['image'] as List<dynamic>? ?? [];
      String coverUrl = '';
      for (final img in images.reversed) {
        if (img is Map<String, dynamic> && img['url'] != null) {
          coverUrl = img['url'].toString();
          break;
        }
      }

      final artistsObj = item['artists'] as Map<String, dynamic>?;
      final primaryArtists = artistsObj?['primary'] as List<dynamic>? ?? [];
      final names = primaryArtists
          .whereType<Map<String, dynamic>>()
          .map((artist) => artist['name']?.toString() ?? '')
          .where((name) => name.isNotEmpty);
      final artistName = names.isEmpty ? 'Unknown' : names.join(', ');

      final albumObj = item['album'] as Map<String, dynamic>?;
      final albumName = albumObj?['name']?.toString() ?? 'Single';

      tracks.add(
        Track(
          id: 'saavn_$id',
          title: name,
          artist: artistName,
          album: albumName,
          coverUrl: coverUrl,
          audioUrl: audioUrl,
          duration: Duration(seconds: durationSec),
          genre: _mapGenre(item['language']?.toString()),
          moods: const [MoodType.happy],
          playCount: (item['playCount'] as num?)?.toInt() ?? 50000,
          countryCode: 'GLOBAL',
          source: 'JioSaavn',
        ),
      );
    }
    final total = (data?['total'] as num?)?.toInt();
    return (
      tracks: tracks,
      hasMore:
          results.isNotEmpty &&
          (total == null
              ? results.length >= limit
              : (page + 1) * limit < total),
    );
  }

  Future<_SourcePage> _searchItunes(
    String query, {
    required String country,
    CancelToken? cancelToken,
  }) async {
    final res = await _dio.get<dynamic>(
      'https://itunes.apple.com/search',
      queryParameters: {
        'term': query,
        'media': 'music',
        'entity': 'song',
        'country': country,
        'limit': 200,
      },
      cancelToken: cancelToken,
    );
    final map = _asMap(res.data);
    final items = map?['results'] as List<dynamic>?;
    if (items == null) throw const FormatException('iTunes search');

    final tracks = <Track>[];
    for (final item in items) {
      if (item is! Map<String, dynamic>) continue;
      final title = item['trackName']?.toString();
      final artist = item['artistName']?.toString();
      if (title == null || artist == null) continue;

      final cover = (item['artworkUrl100']?.toString() ?? '').replaceAll(
        '100x100bb',
        '600x600bb',
      );
      final trackId = item['trackId']?.toString() ?? title.hashCode.toString();
      final durMs = (item['trackTimeMillis'] as num?)?.toInt() ?? 0;
      final rawGenre = item['primaryGenreName']?.toString();

      tracks.add(
        Track(
          id: 'itunes_search_${country}_$trackId',
          title: title,
          artist: artist,
          album: item['collectionName']?.toString() ?? 'Single',
          coverUrl: cover,
          audioUrl: '',
          duration: Duration(milliseconds: durMs),
          genre: _mapGenre(rawGenre, countryCode: country),
          moods: _inferMoods(rawGenre),
          countryCode: country.toUpperCase(),
          source: 'iTunes',
        ),
      );
    }
    return (tracks: tracks, hasMore: false);
  }

  Future<_SourcePage> _searchAudius(
    String query, {
    int page = 0,
    int limit = _searchLimit,
    CancelToken? cancelToken,
  }) async {
    final res = await _dio.get<dynamic>(
      '$_audiusBase/tracks/search',
      queryParameters: {
        'query': query,
        'app_name': 'SoundWaveFlutter',
        'limit': limit,
        'offset': page * limit,
      },
      cancelToken: cancelToken,
    );
    final list = _asMap(res.data)?['data'] as List<dynamic>?;
    if (list == null) throw const FormatException('Audius search');
    return (
      tracks: _parseAudiusList(list, isTrending: false),
      hasMore: list.length >= limit,
    );
  }

  Future<_SourcePage> _searchDeezer(
    String query, {
    required int page,
    CancelToken? cancelToken,
  }) async {
    final res = await _dio.get<dynamic>(
      'https://api.deezer.com/search',
      queryParameters: {
        'q': query,
        'limit': _searchLimit,
        'index': page * _searchLimit,
      },
      cancelToken: cancelToken,
    );
    final map = _asMap(res.data);
    final list = map?['data'] as List<dynamic>?;
    if (list == null) throw const FormatException('Deezer search');
    return (
      tracks: _parseDeezerList(list, isTrendingGlobal: false),
      hasMore: list.isNotEmpty && map?['next'] != null,
    );
  }

  /// Tự động lấy lời bài hát đồng bộ `.lrc` thật từ LRCLIB.
  Future<String?> fetchSyncedLyrics(String title, String artist) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://lrclib.net/api/get',
        queryParameters: {'track_name': title, 'artist_name': artist},
      );
      final map = _asMap(res.data);
      final synced = map?['syncedLyrics']?.toString();
      if (synced != null && synced.trim().isNotEmpty) {
        return synced;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  List<Track> _parseAudiusList(List<dynamic> list, {required bool isTrending}) {
    final parsed = <Track>[];
    for (final item in list) {
      if (item is! Map<String, dynamic>) continue;
      final id = item['id']?.toString();
      final title = item['title']?.toString();
      final user = item['user'] as Map<String, dynamic>?;
      final artist = user?['name']?.toString() ?? 'Audius Artist';
      final artwork = item['artwork'] as Map<String, dynamic>?;
      final coverUrl =
          artwork?['480x480']?.toString() ??
          artwork?['150x150']?.toString() ??
          '';
      final durationSec = (item['duration'] as num?)?.toInt() ?? 0;
      final rawGenre = item['genre']?.toString();

      if (id != null && title != null && item['is_streamable'] != false) {
        final mappedGenre = _mapGenre(rawGenre);
        parsed.add(
          Track(
            id: 'audius_$id',
            title: title,
            artist: artist,
            album: item['mood']?.toString() ?? 'Audius',
            coverUrl: coverUrl,
            audioUrl:
                '$_audiusBase/tracks/$id/stream?app_name=SoundWaveFlutter',
            duration: Duration(seconds: durationSec),
            genre: mappedGenre,
            moods: _inferMoods(rawGenre),
            playCount: (item['play_count'] as num?)?.toInt() ?? 10000,
            isTrendingGlobal: isTrending,
            lofiCategory: mappedGenre == MusicGenre.lofi ? 'Lo-fi Chill' : null,
            countryCode: 'GLOBAL',
            source: 'Audius',
          ),
        );
      }
    }
    return parsed;
  }

  List<Track> _parseDeezerList(
    List<dynamic> list, {
    required bool isTrendingGlobal,
  }) {
    final parsed = <Track>[];
    for (final item in list) {
      if (item is! Map<String, dynamic>) continue;
      final id = item['id']?.toString();
      final title = item['title']?.toString();
      final artistObj = item['artist'] as Map<String, dynamic>?;
      final artist = artistObj?['name']?.toString() ?? 'Unknown';
      final albumObj = item['album'] as Map<String, dynamic>?;
      final album = albumObj?['title']?.toString() ?? 'Single';
      final coverUrl =
          albumObj?['cover_big']?.toString() ??
          albumObj?['cover_medium']?.toString() ??
          '';
      final durationSec = (item['duration'] as num?)?.toInt() ?? 0;

      if (id != null && title != null) {
        parsed.add(
          Track(
            id: 'deezer_$id',
            title: title,
            artist: artist,
            album: album,
            coverUrl: coverUrl,
            audioUrl: '',
            duration: Duration(seconds: durationSec),
            genre: MusicGenre.usUk,
            moods: const [MoodType.happy],
            playCount: (item['rank'] as num?)?.toInt() ?? 50000,
            isTrendingGlobal: isTrendingGlobal,
            countryCode: 'GLOBAL',
            source: 'Deezer',
          ),
        );
      }
    }
    return parsed;
  }

  MusicGenre _mapGenre(String? raw, {String? countryCode}) {
    final g = (raw ?? '').toLowerCase();
    if (g.contains('lo-fi') || g.contains('lofi') || g.contains('ambient')) {
      return MusicGenre.lofi;
    }
    if (g.contains('hip-hop') || g.contains('rap')) return MusicGenre.rapHipHop;
    if (g.contains('electronic') || g.contains('dance') || g.contains('edm')) {
      return MusicGenre.edm;
    }
    if (g.contains('indie') || g.contains('alternative')) {
      return MusicGenre.indie;
    }
    if (g.contains('k-pop') || countryCode == 'kr') return MusicGenre.kPop;
    if (g.contains('v-pop') || countryCode == 'vn') return MusicGenre.vPop;
    if (g.contains('ballad') || g.contains('r&b') || g.contains('soul')) {
      return MusicGenre.ballad;
    }
    return MusicGenre.usUk;
  }

  List<MoodType> _inferMoods(String? raw) {
    final g = (raw ?? '').toLowerCase();
    if (g.contains('lo-fi') || g.contains('ambient') || g.contains('study')) {
      return const [MoodType.focus, MoodType.sleep];
    }
    if (g.contains('electronic') ||
        g.contains('dance') ||
        g.contains('hip-hop')) {
      return const [MoodType.workout, MoodType.happy];
    }
    if (g.contains('ballad') || g.contains('acoustic') || g.contains('indie')) {
      return const [MoodType.reflective];
    }
    return const [MoodType.happy];
  }

  Map<String, dynamic>? _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String && data.isNotEmpty) {
      final decoded = jsonDecode(data);
      if (decoded is Map<String, dynamic>) return decoded;
    }
    return null;
  }
}
