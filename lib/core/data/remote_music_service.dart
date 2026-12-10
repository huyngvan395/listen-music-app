import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/track.dart';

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

/// Dịch vụ lấy dữ liệu nhạc THẬT từ nhiều nguồn công khai không cần API key:
/// 1. Apple Music / iTunes RSS Country Charts (VN, US, KR, JP, GB)
/// 2. iTunes Search API (tìm kiếm bất kỳ bài hát nào trên thế giới)
/// 3. Audius Discovery API (nhạc trọn bài miễn phí & tìm kiếm)
/// 4. Deezer Public Chart & Search API (BXH Toàn cầu & tìm kiếm)
/// 5. LRCLIB API (tự động tải lời bài hát đồng bộ `.lrc` thật)
class RemoteMusicService {
  final Dio _dio;
  String _audiusHost = 'https://discoveryprovider.audius.co';
  bool _audiusHostResolved = false;
  final Map<String, String> _fullAudioCache = {};

  static const List<CountryChartInfo> supportedCountries = [
    CountryChartInfo(code: 'vn', name: 'Việt Nam', flag: '🇻🇳'),
    CountryChartInfo(code: 'us', name: 'Mỹ (US-UK)', flag: '🇺🇸'),
    CountryChartInfo(code: 'kr', name: 'Hàn Quốc (K-Pop)', flag: '🇰🇷'),
    CountryChartInfo(code: 'jp', name: 'Nhật Bản (J-Pop)', flag: '🇯🇵'),
    CountryChartInfo(code: 'gb', name: 'Anh (UK)', flag: '🇬🇧'),
  ];

  RemoteMusicService(this._dio);

  Future<String> _getAudiusHost() async {
    if (_audiusHostResolved) return _audiusHost;
    try {
      final res = await _dio.get<dynamic>('https://api.audius.co');
      final map = _asMap(res.data);
      final hosts = map?['data'] as List<dynamic>?;
      if (hosts != null && hosts.isNotEmpty) {
        _audiusHost = hosts.first.toString();
        _audiusHostResolved = true;
      }
    } catch (_) {
      // Giữ host mặc định
    }
    return _audiusHost;
  }

  /// Lấy BXH thịnh hành theo từng quốc gia từ Apple Music / iTunes RSS + lookup audio stream.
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
        final collName =
            collectionObj?['im:name'] as Map<String, dynamic>?;
        final album = collName?['label']?.toString() ?? 'Single';

        final images = entry['im:image'] as List<dynamic>? ?? [];
        String coverUrl = '';
        if (images.isNotEmpty) {
          final lastImg = images.last as Map<String, dynamic>?;
          coverUrl = (lastImg?['label']?.toString() ?? '')
              .replaceAll('170x170bb', '600x600bb');
        }

        // Tìm link audio/x-m4a trong entry['link']
        String audioUrl = '';
        final links = entry['link'];
        if (links is List) {
          for (final l in links) {
            if (l is Map<String, dynamic>) {
              final attrs = l['attributes'] as Map<String, dynamic>?;
              if (attrs?['type'] == 'audio/x-m4a') {
                audioUrl = attrs?['href']?.toString() ?? '';
                break;
              }
            }
          }
        }

        final catObj = entry['category'] as Map<String, dynamic>?;
        final catAttr = catObj?['attributes'] as Map<String, dynamic>?;
        final rawGenre = catAttr?['label']?.toString();

        if (audioUrl.isEmpty) continue;

        parsed.add(
          Track(
            id: 'itunes_${code}_$trackId',
            title: title,
            artist: artist,
            album: album,
            coverUrl: coverUrl,
            audioUrl: audioUrl,
            duration: const Duration(seconds: 30),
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
      final host = await _getAudiusHost();
      final queryParams = <String, dynamic>{
        'app_name': 'SoundWaveFlutter',
        'limit': limit,
      };
      if (genre != null && genre.isNotEmpty) {
        queryParams['genre'] = genre;
      }

      final res = await _dio.get<dynamic>(
        '$host/v1/tracks/trending',
        queryParameters: queryParams,
      );
      final map = _asMap(res.data);
      final list = map?['data'] as List<dynamic>?;
      if (list == null) return [];

      return _parseAudiusList(list, host, isTrending: true);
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

  /// Tìm kiếm BẤT KỲ bài hát nào trên Audius (trọn bài), JioSaavn (trọn bài),
  /// iTunes và Deezer song song. Ưu tiên nguồn trọn bài lên đầu.
  Future<List<Track>> searchAnySong(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];

    final results = await Future.wait([
      _searchAudius(trimmed, limit: 15),
      _searchJioSaavn(trimmed, limit: 15),
      _searchItunes(trimmed, country: 'vn', limit: 15),
      _searchItunes(trimmed, country: 'us', limit: 15),
      _searchDeezer(trimmed, limit: 15),
    ]);

    final combined = <Track>[];
    final seenKeys = <String>{};

    for (final list in results) {
      for (final track in list) {
        final dedupKey =
            '${track.title.toLowerCase().trim()}__${track.artist.toLowerCase().trim()}';
        if (seenKeys.add(dedupKey)) {
          combined.add(track);
        }
      }
    }
    return combined;
  }

  /// Tự động phân giải luồng âm thanh TRỌN BÀI (Full-length) cho các bài hát
  /// từ BXH Quốc gia (iTunes / Deezer) qua Audius -> JioSaavn -> Piped Audio.
  Future<String?> resolveFullAudioUrl(Track track) async {
    if (!track.isPreviewOnly) return track.audioUrl;
    if (_fullAudioCache.containsKey(track.id)) {
      return _fullAudioCache[track.id];
    }

    final query = '${track.title} ${track.artist}';

    // 1. Thử Audius (trọn bài miễn phí, ổn định nhất)
    final audiusTracks = await _searchAudius(query, limit: 5);
    for (final candidate in audiusTracks) {
      if (candidate.duration.inSeconds >= 75 &&
          _isLooseMatch(track.title, candidate.title)) {
        _fullAudioCache[track.id] = candidate.audioUrl;
        return candidate.audioUrl;
      }
    }

    // 2. Thử JioSaavn Public API (trọn bài 320kbps MP4/M4A)
    final saavnTracks = await _searchJioSaavn(query, limit: 5);
    for (final candidate in saavnTracks) {
      if (candidate.duration.inSeconds >= 75 &&
          _isLooseMatch(track.title, candidate.title)) {
        _fullAudioCache[track.id] = candidate.audioUrl;
        return candidate.audioUrl;
      }
    }

    // 3. Thử Piped Public Audio Instances (trọn bài audio-only stream)
    final pipedUrl = await _resolveViaPiped('$query official audio');
    if (pipedUrl != null && pipedUrl.isNotEmpty) {
      _fullAudioCache[track.id] = pipedUrl;
      return pipedUrl;
    }

    return null;
  }

  bool _isLooseMatch(String a, String b) {
    final na = a.toLowerCase().replaceAll(RegExp(r'[^\w\s]'), '').trim();
    final nb = b.toLowerCase().replaceAll(RegExp(r'[^\w\s]'), '').trim();
    if (na.isEmpty || nb.isEmpty) return false;
    if (nb.contains(na) || na.contains(nb)) return true;
    final wordsA = na.split(RegExp(r'\s+')).where((w) => w.length >= 2).toSet();
    final wordsB = nb.split(RegExp(r'\s+')).where((w) => w.length >= 2).toSet();
    if (wordsA.isEmpty || wordsB.isEmpty) return false;
    final overlap = wordsA.intersection(wordsB).length;
    return overlap >= (wordsA.length * 0.5).ceil();
  }

  Future<List<Track>> _searchJioSaavn(String query, {int limit = 10}) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://saavn.dev/api/search/songs',
        queryParameters: {'query': query, 'limit': limit},
      );
      final map = _asMap(res.data);
      final data = map?['data'] as Map<String, dynamic>?;
      final results = data?['results'] as List<dynamic>?;
      if (results == null) return [];

      final tracks = <Track>[];
      for (final item in results) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id']?.toString();
        final name = item['name']?.toString();
        final durationSec = (item['duration'] as num?)?.toInt() ?? 0;
        if (id == null || name == null || durationSec < 45) continue;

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
        final firstArtist = primaryArtists.isNotEmpty ? primaryArtists.first : null;
        final artistName = (firstArtist is Map && firstArtist['name'] != null)
            ? firstArtist['name'].toString()
            : 'Unknown';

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
      return tracks;
    } catch (_) {
      return [];
    }
  }

  Future<String?> _resolveViaPiped(String query) async {
    const instances = [
      'https://pipedapi.kavin.rocks',
      'https://pipedapi.tokhmi.xyz',
      'https://pipedapi.moomoo.me',
    ];

    for (final base in instances) {
      try {
        final searchRes = await _dio.get<dynamic>(
          '$base/search',
          queryParameters: {'q': query, 'filter': 'music_songs'},
        );
        final searchMap = _asMap(searchRes.data);
        final items = searchMap?['items'] as List<dynamic>?;
        if (items == null || items.isEmpty) continue;

        String? videoId;
        for (final item in items) {
          if (item is! Map<String, dynamic>) continue;
          final dur = (item['duration'] as num?)?.toInt() ?? 0;
          final url = item['url']?.toString() ?? '';
          if (dur >= 60 && dur <= 600 && url.contains('v=')) {
            videoId = url.split('v=').last.split('&').first;
            break;
          }
        }
        if (videoId == null) continue;

        final streamRes = await _dio.get<dynamic>('$base/streams/$videoId');
        final streamMap = _asMap(streamRes.data);
        final audioStreams = streamMap?['audioStreams'] as List<dynamic>?;
        if (audioStreams == null || audioStreams.isEmpty) continue;

        Map<String, dynamic>? bestStream;
        int bestBitrate = -1;
        for (final s in audioStreams) {
          if (s is! Map<String, dynamic>) continue;
          final bitrate = (s['bitrate'] as num?)?.toInt() ?? 0;
          final mime = s['mimeType']?.toString() ?? '';
          if (mime.contains('audio/mp4') || mime.contains('audio/webm')) {
            if (bitrate > bestBitrate && s['url'] != null) {
              bestBitrate = bitrate;
              bestStream = s;
            }
          }
        }
        if (bestStream != null) {
          return bestStream['url'].toString();
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Future<List<Track>> _searchItunes(
    String query, {
    String country = 'vn',
    int limit = 15,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://itunes.apple.com/search',
        queryParameters: {
          'term': query,
          'media': 'music',
          'entity': 'song',
          'country': country,
          'limit': limit,
        },
      );
      final map = _asMap(res.data);
      final items = map?['results'] as List<dynamic>?;
      if (items == null) return [];

      final tracks = <Track>[];
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final preview = item['previewUrl']?.toString() ?? '';
        final title = item['trackName']?.toString();
        final artist = item['artistName']?.toString();
        if (preview.isEmpty || title == null || artist == null) continue;

        final cover = (item['artworkUrl100']?.toString() ?? '')
            .replaceAll('100x100bb', '600x600bb');
        final trackId = item['trackId']?.toString() ?? title.hashCode.toString();
        final durMs = (item['trackTimeMillis'] as num?)?.toInt() ?? 180000;
        final rawGenre = item['primaryGenreName']?.toString();

        tracks.add(
          Track(
            id: 'itunes_search_${country}_$trackId',
            title: title,
            artist: artist,
            album: item['collectionName']?.toString() ?? 'Single',
            coverUrl: cover,
            audioUrl: preview,
            duration: Duration(milliseconds: durMs),
            genre: _mapGenre(rawGenre, countryCode: country),
            moods: _inferMoods(rawGenre),
            countryCode: country.toUpperCase(),
            source: 'iTunes',
          ),
        );
      }
      return tracks;
    } catch (_) {
      return [];
    }
  }

  Future<List<Track>> _searchAudius(String query, {int limit = 15}) async {
    try {
      final host = await _getAudiusHost();
      final res = await _dio.get<dynamic>(
        '$host/v1/tracks/search',
        queryParameters: {
          'query': query,
          'app_name': 'SoundWaveFlutter',
          'limit': limit,
        },
      );
      final map = _asMap(res.data);
      final list = map?['data'] as List<dynamic>?;
      if (list == null) return [];

      return _parseAudiusList(list, host, isTrending: false);
    } catch (_) {
      return [];
    }
  }

  Future<List<Track>> _searchDeezer(String query, {int limit = 15}) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://api.deezer.com/search',
        queryParameters: {'q': query, 'limit': limit},
      );
      final map = _asMap(res.data);
      final list = map?['data'] as List<dynamic>?;
      if (list == null) return [];

      return _parseDeezerList(list, isTrendingGlobal: false);
    } catch (_) {
      return [];
    }
  }

  /// Tự động lấy lời bài hát đồng bộ `.lrc` thật từ LRCLIB.
  Future<String?> fetchSyncedLyrics(String title, String artist) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://lrclib.net/api/get',
        queryParameters: {
          'track_name': title,
          'artist_name': artist,
        },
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

  List<Track> _parseAudiusList(
    List<dynamic> list,
    String host, {
    required bool isTrending,
  }) {
    final parsed = <Track>[];
    for (final item in list) {
      if (item is! Map<String, dynamic>) continue;
      final id = item['id']?.toString();
      final title = item['title']?.toString();
      final user = item['user'] as Map<String, dynamic>?;
      final artist = user?['name']?.toString() ?? 'Audius Artist';
      final artwork = item['artwork'] as Map<String, dynamic>?;
      final coverUrl = artwork?['480x480']?.toString() ??
          artwork?['150x150']?.toString() ??
          '';
      final durationSec = (item['duration'] as num?)?.toInt() ?? 180;
      final rawGenre = item['genre']?.toString();

      if (id != null && title != null && coverUrl.isNotEmpty) {
        final mappedGenre = _mapGenre(rawGenre);
        parsed.add(
          Track(
            id: 'audius_$id',
            title: title,
            artist: artist,
            album: item['mood']?.toString() ?? 'Audius',
            coverUrl: coverUrl,
            audioUrl: '$host/v1/tracks/$id/stream?app_name=SoundWaveFlutter',
            duration: Duration(seconds: durationSec),
            genre: mappedGenre,
            moods: _inferMoods(rawGenre),
            playCount: (item['play_count'] as num?)?.toInt() ?? 10000,
            isTrendingGlobal: isTrending,
            lofiCategory:
                mappedGenre == MusicGenre.lofi ? 'Lo-fi Chill' : null,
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
      final preview = item['preview']?.toString() ?? '';
      final artistObj = item['artist'] as Map<String, dynamic>?;
      final artist = artistObj?['name']?.toString() ?? 'Unknown';
      final albumObj = item['album'] as Map<String, dynamic>?;
      final album = albumObj?['title']?.toString() ?? 'Single';
      final coverUrl = albumObj?['cover_big']?.toString() ??
          albumObj?['cover_medium']?.toString() ??
          '';
      final durationSec = (item['duration'] as num?)?.toInt() ?? 30;

      if (id != null && title != null && preview.isNotEmpty) {
        parsed.add(
          Track(
            id: 'deezer_$id',
            title: title,
            artist: artist,
            album: album,
            coverUrl: coverUrl,
            audioUrl: preview,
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
    if (g.contains('electronic') || g.contains('dance') || g.contains('hip-hop')) {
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
