import 'dart:async';

import 'package:dart_ytmusic_api/types.dart';
import 'package:dart_ytmusic_api/yt_music.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:listen_music_app/core/audio/app_audio_handler.dart';
import 'package:listen_music_app/core/audio/youtube_stream_audio_source.dart';
import 'package:listen_music_app/core/data/full_audio_resolver.dart';
import 'package:listen_music_app/core/data/remote_music_service.dart';
import 'package:listen_music_app/core/models/resolved_audio.dart';
import 'package:listen_music_app/core/models/track.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

const _song = Track(
  id: 'ytm_abcdefghijk',
  videoId: 'abcdefghijk',
  title: 'Đường Về',
  artist: 'An',
  album: 'Single',
  coverUrl: '',
  audioUrl: '',
  duration: Duration(seconds: 225),
  genre: MusicGenre.vPop,
  source: 'YouTube Music',
);

final _direct = Uri.parse('https://example.test/full.m4a');
final _hls = Uri.parse('https://example.test/playlist.m3u8');
final _other = Uri.parse('https://example.test/another.m4a');

const _testUserAgent = 'test-client/1.0';

StreamInfo _videoStream(Uri url) => AudioOnlyStreamInfo.fromJson({
  'videoId': VideoId('abcdefghijk').toJson(),
  'tag': 140,
  'url': url.toString(),
  'container': StreamContainer.mp4.toJson(),
  'size': const FileSize(2200000).toJson(),
  'bitrate': const Bitrate(128000).toJson(),
  'audioCodec': 'mp4a.40.2',
  'qualityLabel': 'AUDIO_QUALITY_MEDIUM',
  'fragments': [],
  'codec': 'audio/mp4',
});

ResolvedAudio _audio(Track track, Uri url, {bool hls = false}) => ResolvedAudio(
  track: track,
  url: url,
  isHls: hls,
  headers: const {'user-agent': _testUserAgent},
  youtubeStream: hls ? null : _videoStream(url),
);

class _TestPlayer extends AudioPlayer {
  final loaded = <AudioSource>[];
  Iterable<Uri> get loadedUrls => loaded.map(
    (source) => switch (source) {
      YoutubeStreamAudioSource(:final streamInfo) => streamInfo.url,
      UriAudioSource(:final uri) => uri,
      _ => throw StateError('Unexpected audio source'),
    },
  );
  final errors = StreamController<PlayerException>.broadcast();
  int playCount = 0;
  int? errorCode;
  bool rejectEverySource = false;
  Future<void> Function(AudioSource)? beforeLoad;
  Duration fakePosition = Duration.zero;
  final playbackStarts = <Duration?>[];

  @override
  Duration get position => fakePosition;
  Duration directDuration = const Duration(seconds: 225);

  @override
  Stream<PlayerException> get errorStream => errors.stream;

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    loaded.add(audioSource);
    playbackStarts.add(initialPosition);
    await beforeLoad?.call(audioSource);
    if ((rejectEverySource || loadedUrls.last == _direct) &&
        errorCode != null) {
      throw PlayerException(errorCode!, 'HTTP $errorCode', 0);
    }
    if (loadedUrls.last == _direct) return directDuration;
    return const Duration(seconds: 225);
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> play() async {
    playCount++;
  }

  @override
  Future<void> dispose() async {
    await errors.close();
    await super.dispose();
  }
}

class _TestMusic implements YTMusic {
  final songs = <SongDetailed>[];
  final videos = <VideoDetailed>[];
  final playlistQueries = <String>[];
  final searchQueries = <String>[];

  @override
  Future<YTMusic> initialize({
    String? cookies,
    String? gl,
    String? hl,
    String? ytMusicHomeRawHtml,
  }) async => this;

  @override
  Future<List<SongDetailed>> searchSongs(String query) async {
    searchQueries.add(query);
    return songs;
  }

  @override
  Future<List<VideoDetailed>> searchVideos(String query) async => videos;

  @override
  Future<List<PlaylistDetailed>> searchPlaylists(String query) async {
    playlistQueries.add(query);
    return [
      PlaylistDetailed(
        type: 'PLAYLIST',
        playlistId: 'PLexample',
        name: query,
        artist: ArtistBasic(name: 'YouTube Music'),
        thumbnails: [],
      ),
    ];
  }

  @override
  Future<List<VideoDetailed>> getPlaylistVideos(String playlistId) async =>
      videos;

  @override
  Future<List<HomeSection>> getHomeSections() async => [
    HomeSection(title: 'Mới', contents: songs),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SongDetailed _songResult({String id = 'abcdefghijk', int? seconds = 225}) =>
    SongDetailed(
      type: 'SONG',
      videoId: id,
      name: 'Đường Về',
      artist: ArtistBasic(name: 'An'),
      duration: seconds,
      thumbnails: [
        ThumbnailFull(
          url: 'https://lh3.googleusercontent.com/art=w120-h120',
          width: 120,
          height: 120,
        ),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'validates YouTube media using query ranges and the manifest client',
    () async {
      final requests = <http.Request>[];
      final apiClient = YoutubeApiClient.ios;
      final client = YouTubeMediaClient(
        apiClient,
        MockClient((request) async {
          requests.add(request);
          return http.Response(
            '',
            requests.length == 1 ? 206 : 403,
            headers: {
              'content-range': 'bytes 0-0/2000000',
              'content-length': '1',
            },
          );
        }),
      );
      addTearDown(client.close);
      final uri = Uri.parse('https://media.googlevideo.com/videoplayback');

      final head = await client.head(uri);
      expect(head.statusCode, 206);
      expect(head.headers['content-length'], '2000000');
      expect((await client.head(uri)).statusCode, 403);
      expect(requests.map((request) => request.method), ['GET', 'GET']);
      expect(requests.first.url.queryParameters['range'], '0-0');
      expect(requests.first.headers['range'], isNull);
      expect(
        requests.first.headers['user-agent'],
        startsWith('com.google.ios.youtube/'),
      );
    },
  );

  test('legacy library entries discard old audio URLs and keep their ID', () {
    final stored = _song.toJson()
      ..['id'] = 'itunes_vn_123'
      ..['source'] = 'iTunes'
      ..['videoId'] = null
      ..['audioUrl'] = 'https://example.test/legacy.m4a'
      ..['previewUrl'] = 'https://example.test/legacy.m4a';
    final restored = Track.fromJson(stored);
    expect(restored.id, 'itunes_vn_123');
    expect(restored.title, 'Đường Về');
    expect(restored.audiusStream, isNull);
    expect(restored.audioUrl, isEmpty);
    expect(restored.toJson(), isNot(contains('previewUrl')));
  });

  test('switches to HLS after a 403 and sends media headers', () async {
    final player = _TestPlayer()..errorCode = 403;
    final rejected = <Uri>[];
    final loaded = <Uri>[];
    final handler = AppAudioHandler(player: player);
    handler.resolveAudio = (track) => Stream.fromIterable([
      _audio(track, _direct),
      _audio(track, _hls, hls: true),
    ]);
    handler.onAudioRejected = (source) => rejected.add(source.url);
    handler.onAudioLoaded = (_, source) => loaded.add(source.url);
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_song);

    expect(player.loadedUrls, [_direct, _hls]);
    expect(player.loaded.first, isA<YoutubeStreamAudioSource>());
    expect(player.loaded.last, isA<HlsAudioSource>());
    expect(player.playCount, 1);
    expect(rejected, [_direct]);
    expect(loaded, [_hls]);
    expect(handler.mediaItem.value?.duration, const Duration(seconds: 225));
    expect(await handler.trackLoadStream.first, TrackLoadState.ready);
  });

  test('keeps a failed source status for the full player', () async {
    final player = _TestPlayer()..errorCode = 403;
    final handler = AppAudioHandler(player: player)
      ..resolveAudio = (track) => Stream.value(_audio(track, _direct));
    addTearDown(handler.disposeHandler);

    await handler.playTrack(_song);

    expect(await handler.trackLoadStream.first, TrackLoadState.failed);
    expect((await handler.loadFailureStream.first)?.detail, '403');
  });

  test(
    'rejects a truncated stream when the catalog has full duration',
    () async {
      final player = _TestPlayer()
        ..directDuration = const Duration(seconds: 30);
      final handler = AppAudioHandler(player: player)
        ..resolveAudio = (track) => Stream.fromIterable([
          _audio(track, _direct),
          _audio(track, _hls, hls: true),
        ]);
      addTearDown(handler.disposeHandler);

      await handler.playTrack(_song);

      expect(player.loadedUrls, [_direct, _hls]);
      expect(player.playCount, 1);
      expect(handler.currentTrack?.duration, const Duration(seconds: 225));
    },
  );

  test(
    'updates a legacy queue entry after matching a YouTube Music song',
    () async {
      final player = _TestPlayer();
      final old = Track.fromJson({
        ..._song.toJson(),
        'id': 'deezer_12',
        'videoId': null,
        'source': 'Deezer',
      });
      final handler = AppAudioHandler(player: player)
        ..resolveAudio = (_) => Stream.value(_audio(_song, _direct));
      addTearDown(handler.disposeHandler);

      await handler.playTrack(old);

      expect(handler.currentTrack?.id, 'deezer_12');
      expect(handler.currentTrack?.videoId, _song.videoId);
      expect(handler.queue.value.single.duration, const Duration(seconds: 225));
    },
  );

  test('preloads the next queued track after playback starts', () async {
    final player = _TestPlayer();
    final next = _song.copyWith(id: 'next', videoId: '12345678901');
    final prepared = <String>[];
    final handler = AppAudioHandler(player: player);
    handler.resolveAudio = (track) => Stream.value(_audio(track, _direct));
    handler.preloadAudio = (track) async {
      prepared.add(track.id);
    };
    addTearDown(handler.disposeHandler);

    await handler.setQueueAndPlay([_song, next]);

    expect(prepared, ['next']);
    expect(player.loadedUrls, [_direct]);
  });

  test('late resolution cannot replace a newly selected track', () async {
    final player = _TestPlayer();
    final started = Completer<void>();
    final pending = Completer<void>();
    final handler = AppAudioHandler(player: player)
      ..resolveAudio = (track) async* {
        if (track.id == _song.id) {
          started.complete();
          await pending.future;
          yield _audio(track, _direct);
        } else {
          yield _audio(track, _other);
        }
      };
    addTearDown(handler.disposeHandler);

    final earlier = handler.playTrack(_song);
    await started.future;
    await handler.playTrack(_song.copyWith(id: 'new', videoId: '12345678901'));
    pending.complete();
    await earlier;

    expect(player.loadedUrls, [_other]);
    expect(handler.currentTrack?.id, 'new');
  });

  test(
    'switches once at 00:02, evicts the failed URL and ignores duplicate errors',
    () async {
      final player = _TestPlayer();
      final hlsStarted = Completer<void>();
      final allowHls = Completer<void>();
      final switched = Completer<void>();
      final cache = <Uri>{};
      final rejected = <Uri>[];
      var resolutions = 0;
      player.beforeLoad = (source) async {
        if (source is HlsAudioSource) {
          hlsStarted.complete();
          await allowHls.future;
        }
      };
      final handler = AppAudioHandler(player: player);
      handler.resolveAudio = (track) {
        resolutions++;
        return Stream.fromIterable([
          _audio(track, _direct),
          _audio(track, _direct),
          _audio(track, _hls, hls: true),
        ]);
      };
      handler.onAudioLoaded = (_, audio) {
        cache.add(audio.url);
        if (audio.isHls) switched.complete();
      };
      handler.onAudioRejected = (audio) {
        cache.remove(audio.url);
        rejected.add(audio.url);
      };
      addTearDown(handler.disposeHandler);

      await handler.playTrack(_song);
      expect(cache, {_direct});
      player.fakePosition = const Duration(seconds: 2);
      player.errors.add(PlayerException(403, 'HTTP 403', 0));
      await hlsStarted.future.timeout(const Duration(seconds: 2));
      expect(await handler.trackLoadStream.first, TrackLoadState.switching);
      expect(cache, isEmpty);
      player.errors.add(PlayerException(403, 'HTTP 403', 0));
      player.errors.add(PlayerException(403, 'HTTP 403', 0));
      await Future<void>.delayed(Duration.zero);
      allowHls.complete();
      await switched.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);

      expect(player.loadedUrls, [_direct, _hls]);
      expect(player.playbackStarts, [
        Duration.zero,
        const Duration(seconds: 2),
      ]);
      expect(player.playCount, 2);
      expect(resolutions, 1);
      expect(rejected, [_direct]);
      expect(cache, {_hls});
    },
  );

  test(
    'stops after three distinct sources and retains the last HTTP error',
    () async {
      final player = _TestPlayer()
        ..errorCode = 403
        ..rejectEverySource = true;
      final handler = AppAudioHandler(player: player)
        ..resolveAudio = (track) => Stream.fromIterable([
          _audio(track, _direct),
          _audio(track, _direct),
          _audio(track, _hls, hls: true),
          _audio(track, _other),
          _audio(track, Uri.parse('https://example.test/fourth.m4a')),
        ]);
      addTearDown(handler.disposeHandler);

      await handler.playTrack(_song);

      expect(player.loadedUrls, [_direct, _hls, _other]);
      expect(player.playCount, 0);
      expect(await handler.trackLoadStream.first, TrackLoadState.failed);
      expect((await handler.loadFailureStream.first)?.statusCode, 403);
    },
  );

  test(
    'search maps full duration and cover and retains Audius Lo-fi',
    () async {
      final music = _TestMusic()
        ..songs.addAll([
          _songResult(),
          _songResult(id: '', seconds: 320),
          _songResult(id: '12345678901', seconds: null),
        ]);
      final dio = Dio();
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            expect(request.uri.host, 'discoveryprovider.audius.co');
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'data': [
                    {
                      'id': 'lofi',
                      'title': 'Study',
                      'duration': 200,
                      'genre': 'Lo-Fi',
                      'is_streamable': true,
                      'user': {'name': 'Radio'},
                    },
                    {
                      'id': 'rock',
                      'title': 'Rock',
                      'duration': 200,
                      'genre': 'Rock',
                    },
                  ],
                },
              ),
            );
          },
        ),
      );
      final remote = RemoteMusicService(dio, music: music);

      final result = await remote.searchTracks('duong ve');

      expect(music.searchQueries, ['duong ve']);
      expect(result.tracks.map((track) => track.id), [
        'ytm_abcdefghijk',
        'audius_lofi',
      ]);
      expect(result.tracks.first.videoId, 'abcdefghijk');
      expect(result.tracks.first.duration, const Duration(seconds: 225));
      expect(
        result.tracks.first.coverUrl,
        'https://lh3.googleusercontent.com/art=w600-h600-l90-rj',
      );
      expect(result.tracks.last.lofiCategory, 'Lo-fi Chill');
      expect(result.tracks.last.audiusStream?.path, '/v1/tracks/lofi/stream');
    },
  );

  test(
    'looks up a stored song by title and artist without changing its ID',
    () async {
      final old = Track.fromJson({
        ..._song.toJson(),
        'id': 'itunes_12',
        'videoId': null,
        'source': 'iTunes',
      });
      final music = _TestMusic()..songs.add(_songResult());
      final dio = Dio();
      addTearDown(dio.close);

      final resolved = await RemoteMusicService(
        dio,
        music: music,
      ).findRecording(old);

      expect(music.searchQueries, ['Đường Về An']);
      expect(resolved?.videoId, 'abcdefghijk');
      expect(resolved?.id, 'itunes_12');
      expect(resolved?.duration, const Duration(seconds: 225));
    },
  );

  test('reads YouTube Music home sections and a regional playlist', () async {
    final music = _TestMusic()
      ..songs.add(_songResult())
      ..videos.add(
        VideoDetailed(
          type: 'VIDEO',
          videoId: 'abcdefghijk',
          name: 'Đường Về',
          artist: ArtistBasic(name: 'An'),
          duration: 225,
          thumbnails: [],
        ),
      );
    final dio = Dio();
    addTearDown(dio.close);
    final remote = RemoteMusicService(dio, music: music);

    expect((await remote.fetchHomeTracks()).single.videoId, 'abcdefghijk');
    final chart = await remote.fetchCountryTopTracks('vn');

    expect(music.playlistQueries.single, contains('Việt Nam'));
    expect(chart.single.isTrendingVn, isTrue);
    expect(chart.single.duration, const Duration(seconds: 225));
  });
}
