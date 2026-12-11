import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/resolved_audio.dart';
import '../models/track.dart';
import 'remote_music_service.dart';

typedef _PreparedAudio = ({
  Track? track,
  List<ResolvedAudio> sources,
  bool usedBackup,
});

class FullAudioResolver {
  static const _manifestBudget = Duration(seconds: 8);
  static const playbackHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': '*/*',
    'Connection': 'keep-alive',
  };

  final RemoteMusicService _catalog;
  final _verified = <String, ({ResolvedAudio source, DateTime expires})>{};
  final _prepared =
      <String, ({Future<_PreparedAudio> choices, DateTime expires})>{};

  FullAudioResolver(this._catalog);

  String _key(Track track) => track.videoId ?? track.id;

  Future<void> preload(Track track) async {
    if (track.audiusStream == null && _cached(track) == null) {
      await _prepare(track);
    }
  }

  void confirm(Track original, ResolvedAudio audio) {
    if (audio.track.videoId == null) return;
    if (_verified.length >= 64 && !_verified.containsKey(_key(audio.track))) {
      _verified.remove(_verified.keys.first);
    }
    final expires = DateTime.now().add(const Duration(minutes: 8));
    final cached = (source: audio, expires: expires);
    _verified[_key(audio.track)] = cached;
    if (_key(original) != _key(audio.track)) _verified[_key(original)] = cached;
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
    final seen = <Uri>{};
    final cached = _cached(track);
    if (cached != null) {
      seen.add(cached.url);
      yield ResolvedAudio(
        track: _metadata(track, cached.track),
        url: cached.url,
        isHls: cached.isHls,
        headers: cached.headers,
      );
    }

    final primary = await _prepare(track);
    for (final source in primary.sources) {
      if (_isValid(source.url) && seen.add(source.url)) yield source;
    }
    if (kIsWeb || primary.usedBackup) return;
    final resolved = primary.track ?? cached?.track;
    if (resolved == null) return;
    final backup = await _backupManifest(resolved);
    for (final source in backup) {
      if (_isValid(source.url) && seen.add(source.url)) yield source;
    }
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
    final choices = _primary(track).then((prepared) {
      if (prepared.sources.isEmpty) _prepared.remove(key);
      return prepared;
    });
    _prepared[key] = (
      choices: choices,
      expires: now.add(const Duration(minutes: 2)),
    );
    return choices;
  }

  Future<Track?> _identify(Track track) => track.videoId == null
      ? _catalog.findRecording(track)
      : Future.value(track);

  Future<_PreparedAudio> _primary(Track track) async {
    if (kIsWeb) {
      return (track: null, sources: const <ResolvedAudio>[], usedBackup: false);
    }
    final resolved = await _identify(track);
    if (resolved == null) {
      return (track: null, sources: const <ResolvedAudio>[], usedBackup: false);
    }
    final sources = await _manifest(resolved, [
      YoutubeApiClient.androidVr,
      YoutubeApiClient.safari,
    ]);
    if (sources.isNotEmpty) {
      return (track: resolved, sources: sources, usedBackup: false);
    }
    return (
      track: resolved,
      sources: await _backupManifest(resolved),
      usedBackup: true,
    );
  }

  Future<List<ResolvedAudio>> _backupManifest(Track track) =>
      _manifest(track, [YoutubeApiClient.androidSdkless, YoutubeApiClient.ios]);

  Future<List<ResolvedAudio>> _manifest(
    Track track,
    List<YoutubeApiClient> clients,
  ) async {
    final id = track.videoId;
    if (id == null) return [];
    final youtube = YoutubeExplode(httpClient: YouTubeMediaClient());
    try {
      final manifest = await youtube.videos.streams
          .getManifest(id, ytClients: clients, requireWatchPage: false)
          .timeout(_manifestBudget);
      final audio = manifest.audioOnly
          .where((stream) => stream is! HlsAudioStreamInfo)
          .toList();
      final hls = manifest.hls.toList();
      final muxed = manifest.muxed
          .where((stream) => stream is! HlsMuxedStreamInfo)
          .toList();
      final bestAudio = audio.isEmpty ? null : audio.withHighestBitrate();
      // Ưu tiên rendition chỉ có âm thanh để tránh tải hình khi phát HLS.
      final hlsAudio = hls.whereType<HlsAudioStreamInfo>().toList();
      final hlsChoices = hlsAudio.isEmpty ? hls : hlsAudio;
      final nextAudio = audio.where(
        (stream) => stream.container != bestAudio?.container,
      );
      return [
        if (bestAudio != null)
          ResolvedAudio(
            track: track,
            url: bestAudio.url,
            headers: playbackHeaders,
          ),
        if (hlsChoices.isNotEmpty)
          ResolvedAudio(
            track: track,
            url: hlsChoices.withHighestBitrate().url,
            isHls: true,
            headers: playbackHeaders,
          ),
        if (nextAudio.isNotEmpty)
          ResolvedAudio(
            track: track,
            url: nextAudio.withHighestBitrate().url,
            headers: playbackHeaders,
          ),
        if (muxed.isNotEmpty)
          ResolvedAudio(
            track: track,
            url: muxed.withHighestBitrate().url,
            headers: playbackHeaders,
          ),
      ];
    } catch (_) {
      return [];
    } finally {
      youtube.close();
    }
  }

  bool _isValid(Uri url) {
    final expiry = int.tryParse(url.queryParameters['expire'] ?? '');
    return expiry == null ||
        expiry > DateTime.now().millisecondsSinceEpoch ~/ 1000 + 30;
  }

  Track _metadata(Track original, Track found) => original.copyWith(
    videoId: found.videoId,
    duration: found.duration,
    coverUrl: found.coverUrl,
    source: found.source,
    audioUrl: found.audioUrl,
  );
}

class YouTubeMediaClient extends YoutubeHttpClient {
  YouTubeMediaClient([super.httpClient]);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method != 'HEAD' ||
        !request.url.host.endsWith('.googlevideo.com')) {
      return super.send(request);
    }

    // Trình phát mở media bằng GET. CDN có thể từ chối HEAD với cùng URL.
    final probe = http.Request('GET', request.url)
      ..headers.addAll({
        ...FullAudioResolver.playbackHeaders,
        'Range': 'bytes=0-0',
      });
    final response = await super.send(probe);
    await response.stream.listen((_) {}).cancel();
    final length = response.statusCode == 206
        ? int.tryParse(response.headers['content-range']?.split('/').last ?? '')
        : null;
    return http.StreamedResponse(
      const Stream<List<int>>.empty(),
      response.statusCode,
      headers: {
        ...response.headers,
        if (length != null) 'content-length': length.toString(),
      },
      request: request,
    );
  }
}
