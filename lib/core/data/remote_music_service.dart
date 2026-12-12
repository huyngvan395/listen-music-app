import 'package:dio/dio.dart';

import '../models/track.dart';
import '../utils/vietnamese_normalizer.dart';
import 'audius_service.dart';
import 'soundcloud_service.dart';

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

typedef _TrackPage = ({List<Track> tracks, int? nextOffset});

class RemoteMusicService {
  static const supportedCountries = [
    CountryChartInfo(code: 'vn', name: 'Việt Nam', flag: '🇻🇳'),
    CountryChartInfo(code: 'us', name: 'Mỹ (US-UK)', flag: '🇺🇸'),
    CountryChartInfo(code: 'kr', name: 'Hàn Quốc (K-Pop)', flag: '🇰🇷'),
    CountryChartInfo(code: 'jp', name: 'Nhật Bản (J-Pop)', flag: '🇯🇵'),
    CountryChartInfo(code: 'gb', name: 'Anh (UK)', flag: '🇬🇧'),
  ];
  static const _chartQueries = {
    'vn': ('Nhạc trẻ Việt Nam', MusicGenre.vPop),
    'global': ('Global Top 50', MusicGenre.usUk),
    'us': ('US-UK Hits', MusicGenre.usUk),
    'kr': ('K-Pop', MusicGenre.kPop),
    'jp': ('J-Pop Hits', MusicGenre.usUk),
    'gb': ('UK Top Hits', MusicGenre.usUk),
  };
  static const _homeQueries = [
    ('V-Pop hot', MusicGenre.vPop, 'VN'),
    ('US-UK Hits', MusicGenre.usUk, 'US'),
    ('K-Pop', MusicGenre.kPop, 'KR'),
    ('Ballad Việt', MusicGenre.ballad, 'VN'),
    ('Remix Việt', MusicGenre.edm, 'VN'),
  ];
  static const _lofiQueries = {
    'Lo-fi Chill': 'Lo-fi',
    'Study Beats': 'Study Beats',
    'Coding Flow': 'Coding Flow',
    'Night Rain': 'Night Rain',
    'Acoustic Cafe': 'Acoustic Cafe',
  };
  static final _audiusTopics = RegExp(
    r'\b(lo fi|lofi|ambient|indie|edm|remix|study beats|night rain|coding flow)\b',
  );

  final Dio _dio;
  final SoundCloudService soundCloud;
  final AudiusService audius;

  RemoteMusicService(
    this._dio, {
    required this.soundCloud,
    required this.audius,
  });

  static String preferredSource(String query) =>
      _audiusTopics.hasMatch(VietnameseNormalizer.normalize(query))
      ? 'Audius'
      : 'SoundCloud';

  Future<List<Track>> fetchHomeTracks() async {
    final lists = await Future.wait([
      for (final (query, genre, country) in _homeQueries)
        _available(
          () async => (await soundCloud.searchTracks(
            query,
            fallbackGenre: genre,
            country: country,
          )).tracks.take(8).toList(),
        ),
      for (final (query, genre) in const [
        ('Indie', MusicGenre.indie),
        ('EDM', MusicGenre.edm),
      ])
        _available(
          () async => (await audius.searchTracks(
            query,
          )).tracks.where((track) => track.genre == genre).take(8).toList(),
        ),
    ]);
    return _unique(lists.expand((tracks) => tracks));
  }

  Future<List<Track>> fetchCountryTopTracks(
    String country, {
    int limit = 25,
  }) async {
    final code = country.toLowerCase();
    final (query, genre) = _chartQueries[code] ?? _chartQueries['global']!;
    final lists = await Future.wait([
      _available(
        () async => (await soundCloud.searchTracks(
          query,
          country: code.toUpperCase(),
          fallbackGenre: genre,
        )).tracks..sort((a, b) => b.playCount.compareTo(a.playCount)),
      ),
      if (code == 'global')
        _available(() => audius.trendingTracks(limit: limit)),
    ]);
    final primary = lists.first;
    final trending = lists.length > 1 ? lists.last : const <Track>[];
    final soundCloudSlots = trending.isEmpty ? limit : limit - limit ~/ 3;
    final ranked = _unique([
      ...primary.take(soundCloudSlots),
      ...trending,
      ...primary.skip(soundCloudSlots),
    ]).take(limit).toList();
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
        _available(
          () async => (await audius.searchTracks(
            category.value,
            lofiCategory: category.key,
          )).tracks,
        ),
    ]);
    final seen = <String>{};
    return [
      for (final tracks in lists)
        ...tracks.where((track) => seen.add(track.id)).take(6),
    ];
  }

  Future<RemoteSearchPage> searchTracks(
    String query, {
    Map<String, int>? pages,
    CancelToken? cancelToken,
  }) async {
    final preferred = preferredSource(query);
    final sources = [
      preferred,
      preferred == 'Audius' ? 'SoundCloud' : 'Audius',
    ];
    final offsets = pages ?? {for (final source in sources) source: 0};
    final requests = sources.where(offsets.containsKey).toList();
    final results = await Future.wait<_TrackPage?>([
      for (final source in requests)
        _searchSource(source, query, offsets[source]!, cancelToken),
    ]);
    final tracks = <Track>[];
    final nextPages = <String, int>{};
    var hasErrors = false;
    for (var i = 0; i < requests.length; i++) {
      final source = requests[i];
      final page = results[i];
      if (page == null) {
        hasErrors = true;
        nextPages[source] = offsets[source]!;
        continue;
      }
      tracks.addAll(page.tracks);
      if (page.nextOffset case final next?) nextPages[source] = next;
    }
    final recordings = <(String, String)>{};
    return (
      tracks: _unique(
        tracks,
      ).where((track) => recordings.add(track.recordingKey)).toList(),
      nextPages: nextPages,
      hasErrors: hasErrors,
    );
  }

  Future<_TrackPage?> _searchSource(
    String source,
    String query,
    int offset,
    CancelToken? cancelToken,
  ) async {
    try {
      return await (source == 'Audius'
          ? audius.searchTracks(query, offset: offset, cancelToken: cancelToken)
          : soundCloud.searchTracks(
              query,
              offset: offset,
              cancelToken: cancelToken,
            ));
    } catch (_) {
      if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
      return null;
    }
  }

  Future<String?> fetchSyncedLyrics(Track track) async {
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

  Future<List<Track>> _available(Future<List<Track>> Function() load) async {
    try {
      return await load();
    } catch (_) {
      return [];
    }
  }

  List<Track> _unique(Iterable<Track> tracks) {
    final seen = <String>{};
    return tracks.where((track) => seen.add(track.id)).toList();
  }
}
