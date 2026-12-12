import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../audio/youtube_stream_audio_source.dart';
import '../models/resolved_audio.dart';
import '../models/track.dart';
import 'remote_music_service.dart';

typedef _ManifestChoices = ({
  List<ResolvedAudio> hls,
  List<ResolvedAudio> progressive,
  AudioStreamFailure? failure,
});
typedef _PreparedAudio = ({Track track, List<_ManifestChoices> preferred});

class FullAudioResolver {
  static const _manifestBudget = Duration(seconds: 7);
  static const _proxyBudget = Duration(seconds: 4);
  static const _pipedHosts = [
    'api.piped.private.coffee',
    'pipedapi.kavin.rocks',
    'pipedapi.leptons.xyz',
  ];
  static const _invidiousHosts = ['inv.nadeko.net', 'invidious.nerdvpn.de'];

  final RemoteMusicService _catalog;
  final _verified = <String, ({ResolvedAudio source, DateTime expires})>{};
  final _prepared =
      <String, ({Future<_PreparedAudio> choices, DateTime expires})>{};

  FullAudioResolver(this._catalog);

  String _key(Track track) => track.videoId ?? track.id;

  Future<void> preload(Track track) async {
    if (!kIsWeb && track.audiusStream == null && _cached(track) == null) {
      await _prepare(track);
    }
  }

  void confirm(Track original, ResolvedAudio audio) {
    if (audio.track.videoId == null) return;
    final expires = DateTime.now().add(const Duration(minutes: 8));
    for (final key in {_key(original), _key(audio.track)}) {
      if (_verified.length >= 64 && !_verified.containsKey(key)) {
        _verified.remove(_verified.keys.first);
      }
      _verified[key] = (source: audio, expires: expires);
    }
  }

  void reject(ResolvedAudio audio) {
    _verified.removeWhere((_, value) => value.source.url == audio.url);
    _prepared.remove(_key(audio.track));
    _prepared.remove(audio.track.id);
  }

  Stream<ResolvedAudio> resolve(Track track) async* {
    final direct = track.audiusStream;
    if (direct != null) {
      yield ResolvedAudio(track: track, url: direct);
      return;
    }
    if (kIsWeb) return;

    final seen = <Uri>{};
    final cached = _cached(track);
    if (cached != null) {
      seen.add(cached.url);
      yield ResolvedAudio(
        track: track.copyWith(
          videoId: cached.track.videoId,
          duration: cached.track.duration,
          coverUrl: cached.track.coverUrl,
          source: cached.track.source,
          audioUrl: cached.track.audioUrl,
        ),
        url: cached.url,
        isHls: cached.isHls,
        headers: cached.headers,
        youtubeStream: cached.youtubeStream,
      );
    }

    final prepared = await _prepare(track);
    AudioStreamFailure? failure;
    for (final manifest in prepared.preferred) {
      for (final source in manifest.hls) {
        if (_isValid(source.url) && seen.add(source.url)) yield source;
      }
    }

    final directManifests = [
      _readManifest(prepared.track, YoutubeApiClient.androidVr),
      ...prepared.preferred.map(Future<_ManifestChoices>.value),
      _readManifest(prepared.track, YoutubeApiClient.tv),
      _readManifest(prepared.track, YoutubeApiClient.androidSdkless),
    ];
    for (final pending in directManifests) {
      final manifest = await pending;
      failure = _preferFailure(failure, manifest.failure);
      for (final source in manifest.hls) {
        if (_isValid(source.url) && seen.add(source.url)) yield source;
      }
      for (final source in manifest.progressive) {
        if (!_isValid(source.url) || !seen.add(source.url)) continue;
        try {
          final probe = YoutubeStreamAudioSource(
            streamInfo: source.youtubeStream!,
            headers: source.headers,
          );
          try {
            await probe.verifyPlayback();
          } finally {
            probe.close();
          }
          yield source;
        } on AudioStreamFailure catch (error) {
          failure = _preferFailure(failure, error);
          if (error.statusCode == 403) break;
        }
      }
    }

    await for (final source in _proxySources(prepared.track)) {
      if (seen.add(source.url)) yield source;
    }
    throw failure ?? const AudioStreamFailure('No stream');
  }

  ResolvedAudio? _cached(Track track) {
    final key = _key(track);
    final cached = _verified[key];
    if (cached != null &&
        cached.expires.isAfter(DateTime.now()) &&
        _isValid(cached.source.url)) {
      return cached.source;
    }
    _verified.remove(key);
    return null;
  }

  Future<_PreparedAudio> _prepare(Track track) {
    final key = _key(track);
    final now = DateTime.now();
    final earlier = _prepared[key];
    if (earlier != null && earlier.expires.isAfter(now)) return earlier.choices;
    if (_prepared.length >= 8) _prepared.remove(_prepared.keys.first);
    final choices = _firstManifest(track);
    _prepared[key] = (
      choices: choices,
      expires: now.add(const Duration(minutes: 2)),
    );
    return choices;
  }

  Future<_PreparedAudio> _firstManifest(Track track) async {
    try {
      final resolved = track.videoId == null
          ? await _catalog.findRecording(track)
          : track;
      if (resolved == null) throw const AudioStreamFailure('No stream');
      final manifests = await Future.wait([
        _readManifest(resolved, YoutubeApiClient.ios),
        _readManifest(resolved, YoutubeApiClient.safari),
      ]);
      return (track: resolved, preferred: manifests);
    } catch (_) {
      _prepared.remove(_key(track));
      rethrow;
    }
  }

  AudioStreamFailure? _preferFailure(
    AudioStreamFailure? old,
    AudioStreamFailure? next,
  ) {
    if (next == null ||
        old?.statusCode == 403 ||
        (old != null && next.detail == 'No stream') ||
        (old?.statusCode != null && next.statusCode == null)) {
      return old;
    }
    return next;
  }

  Future<_ManifestChoices> _readManifest(
    Track track,
    YoutubeApiClient client,
  ) async {
    final transport = YouTubeMediaClient(client);
    final youtube = YoutubeExplode(httpClient: transport);
    try {
      final manifest = await youtube.videos.streams
          .getManifest(
            track.videoId!,
            ytClients: [client],
            requireWatchPage: false,
          )
          .timeout(_manifestBudget);
      final hlsAudio = manifest.hls.whereType<HlsAudioStreamInfo>().toList();
      final hls = hlsAudio.isNotEmpty
          ? hlsAudio
          : manifest.hls.cast<StreamInfo>();
      final audio =
          [
              ...manifest.audioOnly.whereType<AudioOnlyStreamInfo>(),
              ...manifest.muxed.whereType<MuxedStreamInfo>(),
            ].where((stream) => stream.size.totalBytes > 0).toList()
            ..sort((a, b) {
              if ((a is AudioOnlyStreamInfo) != (b is AudioOnlyStreamInfo)) {
                return a is AudioOnlyStreamInfo ? -1 : 1;
              }
              if (a.container != b.container) {
                if (a.container == StreamContainer.mp4) return -1;
                if (b.container == StreamContainer.mp4) return 1;
              }
              return b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
            });
      return (
        hls: [
          if (hls.isNotEmpty)
            ResolvedAudio(
              track: track,
              url: hls
                  .reduce(
                    (a, b) => a.bitrate.bitsPerSecond >= b.bitrate.bitsPerSecond
                        ? a
                        : b,
                  )
                  .url,
              isHls: true,
              headers: transport.mediaHeaders,
            ),
        ],
        progressive: [
          for (final stream in audio)
            ResolvedAudio(
              track: track,
              url: stream.url,
              headers: transport.mediaHeaders,
              youtubeStream: stream,
            ),
        ],
        failure: null,
      );
    } catch (error) {
      return (
        hls: <ResolvedAudio>[],
        progressive: <ResolvedAudio>[],
        failure:
            error is VideoUnavailableException ||
                error is VideoUnplayableException
            ? const AudioStreamFailure('No stream')
            : AudioStreamFailure.from(error),
      );
    } finally {
      youtube.close();
    }
  }

  Stream<ResolvedAudio> _proxySources(Track track) async* {
    final client = http.Client();
    final id = track.videoId!;
    try {
      final lists = await Future.wait([
        for (final host in _pipedHosts)
          _proxyCatalog(
            client,
            track,
            Uri.https(host, '/streams/$id'),
            piped: true,
          ),
        for (final host in _invidiousHosts)
          _proxyCatalog(
            client,
            track,
            Uri.https(host, '/api/v1/videos/$id', {
              'local': 'true',
              'fields': 'adaptiveFormats,hlsUrl',
            }),
            piped: false,
          ),
      ]);
      for (final source in lists.expand((list) => list)) {
        if (await _verifyProxy(client, source)) yield source;
      }
    } finally {
      client.close();
    }
  }

  Future<List<ResolvedAudio>> _proxyCatalog(
    http.Client client,
    Track track,
    Uri api, {
    required bool piped,
  }) async {
    try {
      final reply = await client.get(api).timeout(_proxyBudget);
      if (reply.statusCode != 200) return [];
      final data = jsonDecode(reply.body);
      if (data is! Map<String, dynamic>) return [];
      final hls = _proxyUri(api, data[piped ? 'hls' : 'hlsUrl']);
      final streams = data[piped ? 'audioStreams' : 'adaptiveFormats'];
      final resolved = <ResolvedAudio>[
        if (hls != null) ResolvedAudio(track: track, url: hls, isHls: true),
      ];
      if (streams is! List) return resolved;
      final audio = streams.whereType<Map<String, dynamic>>().where((entry) {
        final type = entry['mimeType'] ?? entry['type'];
        return type is String && type.startsWith('audio/');
      }).toList()..sort((a, b) => _bitrate(b).compareTo(_bitrate(a)));
      for (final entry in audio.take(2)) {
        final uri = _proxyUri(api, entry['url']);
        if (uri != null) resolved.add(ResolvedAudio(track: track, url: uri));
      }
      return resolved;
    } catch (_) {
      return [];
    }
  }

  int _bitrate(Map<String, dynamic> stream) =>
      int.tryParse(stream['bitrate'].toString()) ?? 0;

  Uri? _proxyUri(Uri api, Object? value) {
    if (value is! String || value.isEmpty) return null;
    final uri = api.resolve(value);
    final host = uri.host;
    final suffix = api.host
        .split('.')
        .skip(api.host.startsWith('api.piped.') ? 2 : 1)
        .join('.');
    final isPiped = _pipedHosts.contains(api.host);
    final isProxy =
        host == api.host ||
        (isPiped &&
            host.endsWith('.$suffix') &&
            (host.startsWith('pipedproxy.') ||
                host.startsWith('pipedproxy-') ||
                host.startsWith('piped-proxy.')));
    return uri.scheme == 'https' && uri.userInfo.isEmpty && isProxy
        ? uri
        : null;
  }

  Future<bool> _verifyProxy(http.Client client, ResolvedAudio source) async {
    try {
      if (source.isHls) {
        final reply = await client.get(source.url).timeout(_proxyBudget);
        return reply.statusCode == 200 &&
            reply.body.trimLeft().startsWith('#EXTM3U');
      }
      final length = await _proxyRange(client, source.url, 0, 0);
      if (length == null || length <= 0) return false;
      final tail = max(0, length - 4096);
      for (final start in {min(1500000, tail), tail}) {
        final end = min(start + 4095, length - 1);
        if (await _proxyRange(client, source.url, start, end) != length) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<int?> _proxyRange(
    http.Client client,
    Uri uri,
    int start,
    int end,
  ) async {
    final request = http.Request('GET', uri)
      ..headers['Range'] = 'bytes=$start-$end';
    final reply = await client.send(request).timeout(_proxyBudget);
    final prefix = 'bytes $start-$end/';
    final range = reply.headers['content-range'] ?? '';
    if (reply.statusCode != 206 || !range.startsWith(prefix)) {
      await reply.stream.listen((_) {}).cancel();
      return null;
    }
    var length = 0;
    await for (final bytes in reply.stream.timeout(_proxyBudget)) {
      length += bytes.length;
      if (length > end - start + 1) return null;
    }
    return length == end - start + 1
        ? int.tryParse(range.substring(prefix.length))
        : null;
  }

  bool _isValid(Uri url) {
    final expiry = int.tryParse(url.queryParameters['expire'] ?? '');
    return expiry == null ||
        expiry > DateTime.now().millisecondsSinceEpoch ~/ 1000 + 30;
  }
}

class YouTubeMediaClient extends YoutubeHttpClient {
  final Map<String, String> mediaHeaders;

  YouTubeMediaClient(YoutubeApiClient client, [super.httpClient])
    : mediaHeaders = _headersFor(client);

  static Map<String, String> _headersFor(YoutubeApiClient client) {
    final context = client.payload['context'] as Map?;
    final clientInfo = context?['client'] as Map?;
    final userAgent = clientInfo?['userAgent'] as String?;
    return {'accept': '*/*', 'user-agent': ?userAgent};
  }

  @override
  Map<String, String> get headers =>
      {...YoutubeHttpClient.defaultHeaders, ...mediaHeaders}..removeWhere(
        (name, _) => name == 'user-agent' && !mediaHeaders.containsKey(name),
      );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url;
    if (request.method != 'HEAD' || !uri.host.endsWith('.googlevideo.com')) {
      return super.send(request);
    }

    final ranged = uri.path.startsWith('/videoplayback');
    final probe = http.Request(
      'GET',
      ranged ? youtubeByteRange(uri, 0, 0) : uri,
    )..headers.addAll(mediaHeaders);
    final response = await super.send(probe);
    await response.stream.listen((_) {}).cancel();

    final total =
        int.tryParse(
          response.headers['content-range']?.split('/').last ?? '',
        ) ??
        int.tryParse(uri.queryParameters['clen'] ?? '');
    return http.StreamedResponse(
      const Stream<List<int>>.empty(),
      response.statusCode,
      headers: {
        ...response.headers,
        if (ranged && total != null) 'content-length': '$total',
      },
      request: request,
    );
  }
}
