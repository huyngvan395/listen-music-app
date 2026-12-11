import 'dart:convert';

import 'package:dart_ytmusic_api/types.dart';
import 'package:dart_ytmusic_api/yt_music.dart';
import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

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

typedef _TrackPage = ({List<Track> tracks, bool hasMore});

class RemoteMusicService {
  static const _audius = 'https://discoveryprovider.audius.co/v1';
  static const _audiusGateway = 'https://api.audius.co/v1';
  static const _budget = Duration(seconds: 8);
  static const _pageSize = 25;
  static const supportedCountries = [
    CountryChartInfo(code: 'vn', name: 'Việt Nam', flag: '🇻🇳'),
    CountryChartInfo(code: 'us', name: 'Mỹ (US-UK)', flag: '🇺🇸'),
    CountryChartInfo(code: 'kr', name: 'Hàn Quốc (K-Pop)', flag: '🇰🇷'),
    CountryChartInfo(code: 'jp', name: 'Nhật Bản (J-Pop)', flag: '🇯🇵'),
    CountryChartInfo(code: 'gb', name: 'Anh (UK)', flag: '🇬🇧'),
  ];
  static const _chartQueries = {
    'vn': 'BXH Nhạc Trẻ Việt Nam Top V-Pop 2026',
    'global': 'Global Top 50',
    'us': 'US-UK Hits',
    'kr': 'K-Pop Hot',
    'jp': 'Top J-Pop Hits Japan',
    'gb': 'UK Top 50 Hits',
  };
  static const _lofiQueries = {
    'Lo-fi Chill': 'nhạc lofi chill việt',
    'Study Beats': 'lofi hip hop beats',
    'Coding Flow': 'study chill music',
    'Night Rain': 'lofi night rain',
    'Acoustic Cafe': 'acoustic cafe instrumental',
  };

  final Dio _dio;
  final YTMusic _music;
  Future<YTMusic>? _initialization;

  RemoteMusicService(this._dio, {YTMusic? music}) : _music = music ?? YTMusic();

  Future<T> _youtube<T>(Future<T> Function(YTMusic) action) async {
    final init = _initialization ??= _music
        .initialize(gl: 'VN', hl: 'en')
        .timeout(_budget);
    try {
      await init;
    } catch (_) {
      if (identical(_initialization, init)) _initialization = null;
      rethrow;
    }
    return action(_music).timeout(_budget);
  }

  Future<List<Track>> fetchHomeTracks() async {
    try {
      final sections = await _youtube((music) => music.getHomeSections());
      return _unique(
        _mapMusic(sections.expand((section) => section.contents)),
      ).take(24).toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<Track>> fetchCountryTopTracks(
    String country, {
    int limit = 25,
  }) async {
    final code = country.toLowerCase();
    final query = _chartQueries[code] ?? _chartQueries['global']!;
    List<Track> tracks = [];
    try {
      final playlists = await _youtube((music) => music.searchPlaylists(query));
      final playlist = playlists
          .where((entry) => entry.playlistId.isNotEmpty)
          .firstOrNull;
      if (playlist != null) {
        final videos = await _youtube(
          (music) => music.getPlaylistVideos(playlist.playlistId),
        );
        tracks = _mapMusic(videos, country: code);
      }
    } catch (_) {
      // Tìm các bài hát khi playlist khu vực tạm thời không có dữ liệu.
    }
    if (tracks.isEmpty) {
      try {
        tracks = await _searchMusic(query, country: code);
      } catch (_) {
        return [];
      }
    }
    final ranked = _unique(tracks).take(limit).toList();
    return [
      for (var i = 0; i < ranked.length; i++)
        ranked[i].copyWith(
          isTrendingVn: code == 'vn',
          isTrendingGlobal: code == 'global' || code == 'us' || code == 'gb',
          isViralSocial: code == 'global' && i < 10,
        ),
    ];
  }

  Future<List<Track>> fetchLofiTracks() async {
    final lists = await Future.wait([
      for (final category in _lofiQueries.entries)
        _searchMusic(category.value, category: category.key)
            .then((tracks) => tracks.take(6).toList())
            .catchError((Object _) => <Track>[]),
      _searchAudius('lofi chill indie', page: 0)
          .then(
            (page) => page.tracks
                .where((track) => track.lofiCategory != null)
                .toList(),
          )
          .catchError((Object _) => <Track>[]),
    ]);
    return _unique(lists.expand((tracks) => tracks));
  }

  Future<RemoteSearchPage> searchTracks(
    String query, {
    Map<String, int>? pages,
    CancelToken? cancelToken,
  }) async {
    final requests = pages ?? {'songs': 0, 'audius': 0};
    final results = await Future.wait(
      requests.entries.map((entry) async {
        try {
          final result = await (switch (entry.key) {
            'audius' => _searchAudius(
              query,
              page: entry.value,
              cancelToken: cancelToken,
            ),
            'videos' => _searchVideos(
              query,
            ).then((tracks) => (tracks: tracks, hasMore: false)),
            _ => _searchMusic(
              query,
            ).then((tracks) => (tracks: tracks, hasMore: false)),
          });
          return (entry: entry, page: result);
        } catch (_) {
          if (cancelToken?.isCancelled ?? false) {
            throw cancelToken!.cancelError!;
          }
          return (entry: entry, page: null);
        }
      }),
    );
    if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
    final tracks = <Track>[];
    final nextPages = <String, int>{};
    var hasErrors = false;
    for (final result in results) {
      final page = result.page;
      if (page == null) {
        hasErrors = true;
        nextPages[result.entry.key] = result.entry.value;
      } else {
        tracks.addAll(page.tracks);
        if (page.hasMore) nextPages[result.entry.key] = result.entry.value + 1;
      }
    }
    if (pages == null) nextPages['videos'] = 0;
    return (
      tracks: _unique(tracks),
      nextPages: nextPages,
      hasErrors: hasErrors,
    );
  }

  Future<List<Track>> _searchMusic(
    String query, {
    String country = 'global',
    String? category,
  }) async {
    final songs = await _youtube((music) => music.searchSongs(query));
    return _mapMusic(songs, country: country, category: category);
  }

  Future<List<Track>> _searchVideos(String query) async {
    final videos = await _youtube((music) => music.searchVideos(query));
    return _mapMusic(videos);
  }

  Future<Track?> findRecording(Track original) async {
    final query = '${original.title} ${original.artist}';
    final title = VietnameseNormalizer.normalize(original.title);
    final artist = VietnameseNormalizer.normalize(original.artist);
    if (title.isEmpty || artist.isEmpty) return null;
    var exact = <Track>[];
    try {
      final results = await _searchMusic(query);
      exact = results
          .where(
            (track) =>
                VietnameseNormalizer.normalize(track.title) == title &&
                VietnameseNormalizer.normalize(track.artist) == artist,
          )
          .toList();
    } catch (_) {
      // Thử tìm video chính thức nếu danh mục bài hát không phản hồi.
    }
    if (exact.isEmpty) {
      final youtube = YoutubeExplode();
      try {
        final videos = await youtube.search
            .search('$query official audio')
            .timeout(_budget);
        for (final video in videos) {
          final length = video.duration;
          if (length == null ||
              length <= Duration.zero ||
              length.inMinutes > 15) {
            continue;
          }
          final name = VietnameseNormalizer.normalize(video.title);
          final channel = VietnameseNormalizer.normalize(video.author);
          if (!' $name '.contains(' $title ') ||
              !' $name $channel '.contains(' $artist ')) {
            continue;
          }
          if ([
            'cover',
            'karaoke',
            'reaction',
            'sped up',
            'slowed',
            'remix',
          ].any(
            (word) =>
                ' $name '.contains(' $word ') &&
                !' $title '.contains(' $word '),
          )) {
            continue;
          }
          exact.add(
            original.copyWith(
              videoId: video.id.value,
              coverUrl: video.thumbnails.highResUrl,
              duration: length,
            ),
          );
        }
      } catch (_) {
        return null;
      } finally {
        youtube.close();
      }
    }
    if (exact.isEmpty) return null;
    if (original.duration.inSeconds > 60) {
      exact.sort(
        (a, b) => (a.duration - original.duration).abs().compareTo(
          (b.duration - original.duration).abs(),
        ),
      );
    }
    final found = exact.first;
    return original.copyWith(
      videoId: found.videoId,
      coverUrl: found.coverUrl.isEmpty ? original.coverUrl : found.coverUrl,
      duration: found.duration,
      audioUrl: '',
      source: 'YouTube Music',
    );
  }

  List<Track> _mapMusic(
    Iterable<Object?> items, {
    String country = 'global',
    String? category,
  }) {
    final tracks = <Track>[];
    for (final item in items) {
      final info = switch (item) {
        SongDetailed s => (
          s.videoId,
          s.name,
          s.artist.name,
          s.album?.name,
          s.duration,
          s.thumbnails,
        ),
        VideoDetailed v => (
          v.videoId,
          v.name,
          v.artist.name,
          null,
          v.duration,
          v.thumbnails,
        ),
        _ => null,
      };
      if (info == null) continue;
      final (videoId, title, artist, album, seconds, thumbnails) = info;
      if (!RegExp(r'^[\w-]{11}$').hasMatch(videoId) ||
          title.trim().isEmpty ||
          seconds == null ||
          seconds <= 0) {
        continue;
      }
      final genre = _genre('$title ${album ?? ''}', country, category);
      tracks.add(
        Track(
          id: 'ytm_$videoId',
          videoId: videoId,
          title: title,
          artist: artist,
          album: album ?? 'YouTube Music',
          coverUrl: _cover(thumbnails, videoId),
          audioUrl: '',
          duration: Duration(seconds: seconds),
          genre: genre,
          moods: _moods(genre),
          lofiCategory:
              category ?? (genre == MusicGenre.lofi ? 'Lo-fi Chill' : null),
          countryCode: country.toUpperCase(),
          source: 'YouTube Music',
        ),
      );
    }
    return tracks;
  }

  String _cover(List<ThumbnailFull> thumbnails, String videoId) {
    if (thumbnails.isEmpty) {
      return 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
    }
    final best = thumbnails.reduce((a, b) => a.width >= b.width ? a : b);
    final url = Uri.tryParse(best.url);
    if (url?.host == 'lh3.googleusercontent.com') {
      return '${best.url.split('=').first}=w600-h600-l90-rj';
    }
    return best.url;
  }

  Future<_TrackPage> _searchAudius(
    String query, {
    required int page,
    CancelToken? cancelToken,
  }) async {
    List? items;
    var base = _audius;
    for (final host in [_audius, _audiusGateway]) {
      try {
        final response = await _dio.get<dynamic>(
          '$host/tracks/search',
          queryParameters: {
            'query': query,
            'app_name': 'SoundWaveFlutter',
            'limit': _pageSize,
            'offset': page * _pageSize,
          },
          options: Options(receiveTimeout: const Duration(seconds: 5)),
          cancelToken: cancelToken,
        );
        final map = response.data is String
            ? jsonDecode(response.data as String)
            : response.data;
        if (map is Map && map['data'] is List) {
          items = map['data'] as List;
          base = host;
          break;
        }
      } catch (_) {
        if (cancelToken?.isCancelled ?? false) rethrow;
      }
    }
    if (items == null) throw const FormatException('Audius search');
    final tracks = <Track>[];
    for (final item in items.whereType<Map<String, dynamic>>()) {
      final id = item['id']?.toString();
      final title = item['title']?.toString();
      final duration = (item['duration'] as num?)?.toInt() ?? 0;
      final genre = _genre(item['genre']?.toString() ?? '', 'global', null);
      if (id == null ||
          title == null ||
          duration <= 0 ||
          item['is_streamable'] == false ||
          (genre != MusicGenre.lofi && genre != MusicGenre.indie)) {
        continue;
      }
      final artist = item['user'] as Map?;
      final artwork = item['artwork'] as Map?;
      tracks.add(
        Track(
          id: 'audius_$id',
          title: title,
          artist: artist?['name']?.toString() ?? 'Audius',
          album: 'Audius',
          coverUrl:
              artwork?['480x480']?.toString() ??
              artwork?['150x150']?.toString() ??
              '',
          audioUrl: '$base/tracks/$id/stream?app_name=SoundWaveFlutter',
          duration: Duration(seconds: duration),
          genre: genre,
          moods: _moods(genre),
          lofiCategory: genre == MusicGenre.lofi ? 'Lo-fi Chill' : null,
          playCount: (item['play_count'] as num?)?.toInt() ?? 0,
          source: 'Audius',
        ),
      );
    }
    return (tracks: tracks, hasMore: items.length >= _pageSize);
  }

  Future<String?> fetchSyncedLyrics(Track track) async {
    final id = track.videoId;
    if (id != null) {
      try {
        final lyrics = await _youtube((music) => music.getTimedLyrics(id));
        final lines = <String>[];
        for (final line in lyrics?.timedLyricsData ?? <TimedLyricsData>[]) {
          final text = line.lyricLine?.trim();
          final start = line.cueRange?.startTimeMilliseconds;
          if (text == null || text.isEmpty || start == null || start < 0) {
            continue;
          }
          final minutes = (start ~/ 60000).toString().padLeft(2, '0');
          final seconds = (start ~/ 1000 % 60).toString().padLeft(2, '0');
          final fraction = (start % 1000).toString().padLeft(3, '0');
          lines.add('[$minutes:$seconds.$fraction]$text');
        }
        if (lines.isNotEmpty) return lines.join('\n');
      } catch (_) {
        // LRCLIB có thể có lời đồng bộ cho bản thu này.
      }
    }
    try {
      final response = await _dio.get<dynamic>(
        'https://lrclib.net/api/get',
        queryParameters: {
          'track_name': track.title,
          'artist_name': track.artist,
          if (track.duration > Duration.zero)
            'duration': track.duration.inSeconds,
        },
      );
      final map = response.data;
      return map is Map ? map['syncedLyrics'] as String? : null;
    } catch (_) {
      return null;
    }
  }

  List<Track> _unique(Iterable<Track> tracks) {
    final seen = <String>{};
    return [
      for (final track in tracks)
        if (seen.add(track.id)) track,
    ];
  }

  MusicGenre _genre(String value, String country, String? category) {
    final text = VietnameseNormalizer.normalize(value);
    if (category != null ||
        RegExp(r'\b(lo fi|lofi|ambient)\b').hasMatch(text)) {
      return MusicGenre.lofi;
    }
    if (RegExp(r'\b(indie|alternative)\b').hasMatch(text)) {
      return MusicGenre.indie;
    }
    if (RegExp(r'\b(hip hop|hiphop|rap)\b').hasMatch(text)) {
      return MusicGenre.rapHipHop;
    }
    if (RegExp(r'\b(electronic|edm|dance)\b').hasMatch(text)) {
      return MusicGenre.edm;
    }
    if (text.contains('ballad')) return MusicGenre.ballad;
    if (country == 'kr' || text.contains('k pop')) return MusicGenre.kPop;
    if (country == 'vn' || text.contains('v pop')) return MusicGenre.vPop;
    return MusicGenre.usUk;
  }

  List<MoodType> _moods(MusicGenre genre) => switch (genre) {
    MusicGenre.lofi => const [MoodType.focus, MoodType.sleep],
    MusicGenre.indie || MusicGenre.ballad => const [MoodType.reflective],
    MusicGenre.rapHipHop ||
    MusicGenre.edm => const [MoodType.workout, MoodType.happy],
    _ => const [MoodType.happy],
  };
}
