import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../audio/youtube_stream_audio_source.dart';
import '../models/resolved_audio.dart';
import '../models/track.dart';
import 'remote_music_service.dart';

typedef _PreparedAudio = ({
  Track track,
  List<ResolvedAudio> sources,
  int nextClient,
});

class FullAudioResolver {
  static const _manifestBudget = Duration(seconds: 7);
  static final _clients = [
    YoutubeApiClient.tv,
    YoutubeApiClient.androidVr,
    YoutubeApiClient.ios,
    YoutubeApiClient.safari,
    YoutubeApiClient.androidSdkless,
  ];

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
    for (final source in prepared.sources) {
      if (_isValid(source.url) && seen.add(source.url)) yield source;
    }

    AudioStreamFailure? failure;
    for (var i = prepared.nextClient; i < _clients.length; i++) {
      try {
        final sources = await _manifest(prepared.track, _clients[i]);
        for (final source in sources) {
          if (_isValid(source.url) && seen.add(source.url)) yield source;
        }
      } on AudioStreamFailure catch (error) {
        failure = _preferFailure(failure, error);
      }
    }
    if (failure != null) throw failure;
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

      AudioStreamFailure? failure;
      for (var i = 0; i < _clients.length; i++) {
        try {
          final sources = await _manifest(resolved, _clients[i]);
          if (sources.isNotEmpty) {
            return (track: resolved, sources: sources, nextClient: i + 1);
          }
        } on AudioStreamFailure catch (error) {
          failure = _preferFailure(failure, error);
        }
      }
      throw failure ?? const AudioStreamFailure('No stream');
    } catch (_) {
      _prepared.remove(_key(track));
      rethrow;
    }
  }

  AudioStreamFailure _preferFailure(
    AudioStreamFailure? old,
    AudioStreamFailure next,
  ) {
    if (old?.statusCode == 403 ||
        (old?.statusCode != null && next.statusCode == null)) {
      return old!;
    }
    return next;
  }

  Future<List<ResolvedAudio>> _manifest(
    Track track,
    YoutubeApiClient client,
  ) async {
    final id = track.videoId;
    if (id == null) return [];
    final transport = YouTubeMediaClient(client);
    final youtube = YoutubeExplode(httpClient: transport);
    try {
      final manifest = await youtube.videos.streams
          .getManifest(id, ytClients: [client], requireWatchPage: false)
          .timeout(_manifestBudget);
      final audio =
          manifest.audioOnly
              .whereType<AudioOnlyStreamInfo>()
              .where((stream) => stream.size.totalBytes > 0)
              .toList()
            ..sort((a, b) {
              final isAacA = a.container == StreamContainer.mp4;
              final isAacB = b.container == StreamContainer.mp4;
              if (isAacA != isAacB) return isAacA ? -1 : 1;
              return b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
            });
      final hlsAudio = manifest.hls.whereType<HlsAudioStreamInfo>().toList();
      final Iterable<StreamInfo> hls = hlsAudio.isEmpty
          ? manifest.hls.cast<StreamInfo>()
          : hlsAudio;
      final hlsSource = hls.isEmpty
          ? null
          : ResolvedAudio(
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
            );

      return [
        if (client == YoutubeApiClient.safari && hlsSource != null) hlsSource,
        for (final stream in audio)
          ResolvedAudio(
            track: track,
            url: stream.url,
            headers: transport.mediaHeaders,
            youtubeStream: stream,
          ),
        if (client != YoutubeApiClient.safari && hlsSource != null) hlsSource,
      ];
    } catch (error) {
      if (error is VideoUnavailableException ||
          error is VideoUnplayableException) {
        throw const AudioStreamFailure('No stream');
      }
      throw AudioStreamFailure.from(error);
    } finally {
      youtube.close();
    }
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
