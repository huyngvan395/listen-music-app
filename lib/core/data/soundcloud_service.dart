import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';

/// Bản thu dùng để đối chiếu nhịp, không nhất thiết phát được.
typedef Recording = ({String title, Duration duration, String waveformUrl});

class SoundCloudService {
  static const _apiHost = 'api-v2.soundcloud.com';
  static const _preferencesKey = 'soundcloud_client_id';
  static const _pageSize = 40;
  static const _webApiBaseUrl = String.fromEnvironment('WEB_API_BASE_URL');
  static const _browserHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
  };
  static final _assetUrl = RegExp(
    r'''https://a-v2\.sndcdn\.com/assets/[^"'\s<>]+\.js''',
  );
  static final _clientIdPattern = RegExp(r'client_id:"([a-zA-Z0-9]{32})"');
  static final _validId = RegExp(r'^[a-zA-Z0-9]{32}$');
  static final _streamPath = RegExp(r'/stream(?:/(?:hls|progressive))?$');

  final Dio _dio;
  final SharedPreferences _prefs;
  String? _clientId;
  Future<String>? _discovery;
  final _comments = <String, Future<List<String>>>{};

  SoundCloudService(this._dio, this._prefs) {
    final saved = _prefs.getString(_preferencesKey);
    if (saved != null && _validId.hasMatch(saved)) _clientId = saved;
  }

  Future<String> getClientId({String? rejected}) {
    if (kIsWeb) return _getWebClientId();
    if (_discovery case final discovery?) return discovery;
    final current = _clientId;
    if (current != null && current != rejected) return Future.value(current);
    return _discovery = _discoverClientId(rejected).whenComplete(() {
      _discovery = null;
    });
  }

  Future<String> _getWebClientId() async {
    final response = await _proxy({'action': 'client_id'});
    final body = response.data;
    if (body case {'client_id': final String id} when _validId.hasMatch(id)) {
      return id;
    }
    throw const FormatException('SoundCloud client ID is unavailable');
  }

  Future<Response<dynamic>> _proxy(
    Map<String, String> query, {
    CancelToken? cancelToken,
  }) {
    final base = _webApiBaseUrl.isEmpty ? Uri.base : Uri.parse(_webApiBaseUrl);
    final endpoint = base.resolve('/api/sc').replace(queryParameters: query);
    return _dio.getUri<dynamic>(endpoint, cancelToken: cancelToken);
  }

  Future<String> _discoverClientId(String? rejected) async {
    if (rejected != null) {
      _clientId = null;
      await _prefs.remove(_preferencesKey);
    }
    final options = Options(
      headers: _browserHeaders,
      receiveTimeout: const Duration(seconds: 5),
    );
    final home = await _dio.get<String>(
      'https://soundcloud.com',
      options: options,
    );
    final assets = _assetUrl
        .allMatches(home.data ?? '')
        .map((match) => match[0]!)
        .toSet()
        .toList();
    for (final asset in assets.reversed) {
      try {
        final script = await _dio.get<String>(asset, options: options);
        final id = _clientIdPattern.firstMatch(script.data ?? '')?[1];
        if (id == null) continue;
        await _prefs.setString(_preferencesKey, id);
        return _clientId = id;
      } on DioException {
        // An individual asset may be missing from the CDN.
      }
    }
    throw const FormatException('SoundCloud client ID is unavailable');
  }

  Future<Response<dynamic>> _get(
    Uri uri, {
    Map<String, dynamic> query = const {},
    CancelToken? cancelToken,
  }) async {
    Future<Response<dynamic>> request(String clientId) => _dio.getUri<dynamic>(
      uri.replace(
        queryParameters: {
          ...uri.queryParameters,
          ...query,
          'client_id': clientId,
        },
      ),
      cancelToken: cancelToken,
    );
    final id = await getClientId();
    try {
      return await request(id);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if ((status != 401 && status != 403) ||
          cancelToken?.isCancelled == true) {
        rethrow;
      }
      final refreshed = await getClientId(rejected: id);
      if (refreshed == id) rethrow;
      return request(refreshed);
    }
  }

  Future<({List<Track> tracks, int? nextOffset})> searchTracks(
    String query, {
    int offset = 0,
    CancelToken? cancelToken,
    MusicGenre fallbackGenre = MusicGenre.usUk,
    String country = 'GLOBAL',
  }) async {
    final body = await _search(query, offset, cancelToken);
    final items = body['collection'] as List;
    final nextUrl = Uri.tryParse(body['next_href']?.toString() ?? '');
    final next = int.tryParse(nextUrl?.queryParameters['offset'] ?? '');
    final hasMore = body.containsKey('next_href')
        ? body['next_href'] != null
        : items.length >= _pageSize;
    return (
      tracks: [
        for (final item in items.whereType<Map>())
          ?_track(item, fallbackGenre, country),
      ],
      nextOffset: switch (next) {
        final next? when next > offset => next,
        _ when hasMore && items.isNotEmpty => offset + items.length,
        _ => null,
      },
    );
  }

  /// Tìm bản thu để đối chiếu, gồm cả bản phát hành chính thức chỉ cho nghe thử:
  /// chúng không phát được nhưng waveform vẫn là của cả bài (`full_duration`).
  Future<List<Recording>> searchRecordings(String query) async {
    final body = await _search(query, 0, null);
    return [
      for (final item in (body['collection'] as List).whereType<Map>())
        if ((
              item['title'],
              item['full_duration'] ?? item['duration'],
              _waveformUrl(item['waveform_url']),
            )
            case (final String title, final num duration, final String url))
          (
            title: title.trim(),
            duration: Duration(milliseconds: duration.round()),
            waveformUrl: url,
          ),
    ];
  }

  Future<Map> _search(
    String query,
    int offset,
    CancelToken? cancelToken,
  ) async {
    final parameters = {'q': query, 'limit': '$_pageSize', 'offset': '$offset'};
    final response = kIsWeb
        ? await _proxy({
            'action': 'search',
            ...parameters,
          }, cancelToken: cancelToken)
        : await _get(
            Uri.https(_apiHost, '/search/tracks'),
            query: parameters,
            cancelToken: cancelToken,
          );
    final body = response.data;
    if (body is! Map || body['collection'] is! List) {
      throw const FormatException('Invalid SoundCloud search response');
    }
    return body;
  }

  Future<Uri> resolveStreamUrl(Uri transcodingUrl) async {
    if (!_isTranscodingUrl(transcodingUrl)) {
      throw const FormatException('Invalid SoundCloud transcoding URL');
    }
    final response = kIsWeb
        ? await _proxy({'action': 'resolve', 'url': transcodingUrl.toString()})
        : await _get(transcodingUrl);
    final body = response.data;
    final url = body is Map
        ? Track.audioUri(body['url']?.toString() ?? '')
        : null;
    if (url == null) {
      throw const FormatException('Missing SoundCloud stream URL');
    }
    return url;
  }

  Future<List<String>> fetchComments(String trackId) async {
    if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(trackId)) return const [];
    final request = _comments.putIfAbsent(
      trackId,
      () => _fetchComments(trackId),
    );
    try {
      return await request;
    } catch (_) {
      if (identical(_comments[trackId], request)) _comments.remove(trackId);
      rethrow;
    }
  }

  Future<List<String>> _fetchComments(String trackId) async {
    final response = kIsWeb
        ? await _proxy({'action': 'comments', 'track_id': trackId})
        : await _get(
            Uri.https(_apiHost, '/tracks/$trackId/comments'),
            query: {
              'limit': '50',
              'offset': '0',
              'threaded': '1',
              'linked_partitioning': '1',
            },
          );
    final body = response.data;
    if (body is! Map || body['collection'] is! List) {
      throw const FormatException('Invalid SoundCloud comments response');
    }
    return (body['collection'] as List)
        .whereType<Map>()
        .map((comment) => comment['body'])
        .whereType<String>()
        .toList();
  }

  static bool _isTranscodingUrl(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == _apiHost &&
      uri.path.startsWith('/media/') &&
      _streamPath.hasMatch(uri.path);

  static String? _waveformUrl(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    if (uri == null || uri.scheme != 'https' || uri.host != 'wave.sndcdn.com') {
      return null;
    }
    return uri
        .replace(path: uri.path.replaceFirst(RegExp(r'\.png$'), '.json'))
        .toString();
  }

  Track? _track(Map item, MusicGenre fallbackGenre, String country) {
    final policy = item['policy'];
    final duration = (item['duration'] as num?)?.toInt() ?? 0;
    final id = item['id'];
    final title = item['title']?.toString().trim() ?? '';
    if (item['streamable'] != true ||
        policy == 'SNIP' ||
        policy == 'BLOCK' ||
        duration < 45000 ||
        id == null ||
        title.isEmpty) {
      return null;
    }

    final transcodings = (item['media'] as Map?)?['transcodings'];
    if (transcodings is! List) return null;
    String? progressive;
    String? hls;
    for (final entry in transcodings.whereType<Map>()) {
      if (entry['snipped'] == true) continue;
      final uri = Uri.tryParse(entry['url']?.toString() ?? '');
      if (uri == null || !_isTranscodingUrl(uri)) continue;
      final format = entry['format'] as Map?;
      switch (format?['protocol']) {
        case 'progressive':
          if (progressive == null || format?['mime_type'] == 'audio/mpeg') {
            progressive = uri.toString();
          }
        case 'hls':
          hls ??= uri.toString();
      }
    }
    if (progressive == null && hls == null) return null;

    final user = item['user'] as Map?;
    final publisher = item['publisher_metadata'] as Map?;
    final art = item['artwork_url'] ?? user?['avatar_url'];
    final genre = MusicGenre.fromMetadata(
      '${item['genre'] ?? ''} $title',
      fallback: fallbackGenre,
    );
    return Track(
      id: 'soundcloud_$id',
      title: title,
      artist:
          publisher?['artist']?.toString() ??
          user?['username']?.toString() ??
          'SoundCloud',
      album: publisher?['album_title']?.toString() ?? 'Single',
      coverUrl: art?.toString().replaceAll('-large.jpg', '-t500x500.jpg') ?? '',
      audioUrl: '',
      transcodingUrl: progressive,
      hlsTranscodingUrl: hls,
      waveformUrl: _waveformUrl(item['waveform_url']),
      duration: Duration(milliseconds: duration),
      description: item['description'] as String?,
      genre: genre,
      moods: genre.moods,
      playCount: (item['playback_count'] as num?)?.toInt() ?? 0,
      lofiCategory: genre == MusicGenre.lofi ? 'Lo-fi Chill' : null,
      countryCode: country,
      source: 'SoundCloud',
    );
  }
}
