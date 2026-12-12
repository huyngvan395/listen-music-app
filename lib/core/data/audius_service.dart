import 'package:dio/dio.dart';

import '../models/track.dart';

class AudiusService {
  static const _gateway = 'https://api.audius.co';
  static const _fallback = 'https://discoveryprovider.audius.co';
  static const _appName = 'listen_music_app';
  static const _pageSize = 40;

  final Dio _dio;
  Future<List<String>>? _hosts;

  AudiusService(this._dio);

  Future<List<String>> _discoverHosts() async {
    try {
      final response = await _dio.get<dynamic>(
        _gateway,
        options: Options(receiveTimeout: const Duration(seconds: 4)),
      );
      final body = response.data;
      if (body is Map && body['data'] is List) {
        return {
          for (final node in (body['data'] as List).whereType<String>())
            if (Uri.tryParse(node) case final uri?
                when uri.scheme == 'https' && uri.host.isNotEmpty)
              uri.origin,
          _fallback,
        }.toList();
      }
    } on DioException {
      // Older discovery nodes are available if the gateway is down.
    }
    return const [_fallback];
  }

  Future<({List<Track> tracks, int? nextOffset})> searchTracks(
    String query, {
    int offset = 0,
    String? lofiCategory,
    CancelToken? cancelToken,
  }) async {
    final (host, items) = await _getTracks('search', {
      'query': query,
      'limit': _pageSize,
      'offset': offset,
    }, cancelToken: cancelToken);
    return (
      tracks: _mapTracks(host, items, lofiCategory: lofiCategory),
      nextOffset: items.length >= _pageSize ? offset + items.length : null,
    );
  }

  Future<List<Track>> trendingTracks({int limit = 25}) async {
    final (host, items) = await _getTracks('trending', {'limit': limit});
    return _mapTracks(host, items).take(limit).toList();
  }

  Future<(String, List)> _getTracks(
    String endpoint,
    Map<String, dynamic> parameters, {
    CancelToken? cancelToken,
  }) async {
    final hosts = await (_hosts ??= _discoverHosts());
    Object? lastError;
    for (final host in hosts) {
      try {
        final response = await _dio.get<dynamic>(
          '$host/v1/tracks/$endpoint',
          queryParameters: {'app_name': _appName, ...parameters},
          options: Options(receiveTimeout: const Duration(seconds: 5)),
          cancelToken: cancelToken,
        );
        final body = response.data;
        if (body is Map && body['data'] is List) {
          return (host, body['data'] as List);
        }
        lastError = const FormatException('Invalid Audius API response');
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (cancelToken?.isCancelled == true ||
            status == 401 ||
            status == 403 ||
            status == 429) {
          rethrow;
        }
        lastError = error;
      }
    }
    _hosts = null;
    throw lastError ?? const FormatException('No Audius discovery node');
  }

  Stream<Uri> streamUrls(Track track) async* {
    final savedUrl = track.audiusStream;
    if (savedUrl == null) return;
    final id = track.id.substring('audius_'.length);
    final preferred = savedUrl.scheme == 'https' ? savedUrl.origin : null;
    if (preferred != null) yield _streamUrl(preferred, id);

    final hosts = await (_hosts ??= _discoverHosts());
    for (final host in hosts) {
      if (host != preferred) yield _streamUrl(host, id);
    }
  }

  static Uri _streamUrl(String host, String id) => Uri.parse(host).replace(
    pathSegments: ['v1', 'tracks', id, 'stream'],
    queryParameters: {'app_name': _appName},
  );

  List<Track> _mapTracks(String host, List items, {String? lofiCategory}) {
    final tracks = <Track>[];
    for (final item in items.whereType<Map>()) {
      final id = item['id']?.toString();
      final title = item['title']?.toString().trim() ?? '';
      final seconds = (item['duration'] as num?)?.toInt() ?? 0;
      if (id == null ||
          id.isEmpty ||
          title.isEmpty ||
          seconds <= 0 ||
          item['is_streamable'] == false ||
          item['is_stream_gated'] == true ||
          (item['access'] as Map?)?['stream'] == false) {
        continue;
      }
      final genre = lofiCategory != null
          ? MusicGenre.lofi
          : MusicGenre.fromMetadata(
              '${item['genre'] ?? ''} $title',
              fallback: MusicGenre.indie,
            );
      final user = item['user'] as Map?;
      final artwork = item['artwork'] as Map?;
      tracks.add(
        Track(
          id: 'audius_$id',
          title: title,
          artist: user?['name']?.toString() ?? 'Audius',
          album: 'Audius',
          coverUrl:
              (artwork?['480x480'] ?? artwork?['150x150'])?.toString() ?? '',
          audioUrl: _streamUrl(host, id).toString(),
          duration: Duration(seconds: seconds),
          genre: genre,
          moods: genre.moods,
          lofiCategory:
              lofiCategory ?? (genre == MusicGenre.lofi ? 'Lo-fi Chill' : null),
          playCount: (item['play_count'] as num?)?.toInt() ?? 0,
          source: 'Audius',
        ),
      );
    }
    return tracks;
  }
}
