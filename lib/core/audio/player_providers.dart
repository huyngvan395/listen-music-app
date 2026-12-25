import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../data/lyrics_aligner.dart';
import '../data/lyrics_service.dart';
import '../data/music_repository.dart';
import '../models/playlist.dart';
import '../models/resolved_audio.dart';
import '../models/track.dart';
import '../utils/mix_chapter_parser.dart';
import '../utils/track_metadata_cleaner.dart';
import 'app_audio_handler.dart';

final audioHandlerProvider = Provider<AppAudioHandler>((ref) {
  throw UnimplementedError('AppAudioHandler must be overridden in main()');
});

final currentTrackProvider = StreamProvider<Track?>((ref) {
  return ref.watch(audioHandlerProvider).currentTrackStream;
});

final isPlayingProvider = StreamProvider<bool>((ref) {
  return ref.watch(audioHandlerProvider).playingStream;
});

final trackLoadProvider = StreamProvider<TrackLoadState>((ref) {
  return ref.watch(audioHandlerProvider).trackLoadStream;
});

final processingStateProvider = StreamProvider<ProcessingState>((ref) {
  return ref.watch(audioHandlerProvider).processingStateStream;
});

final trackLoadFailureProvider = StreamProvider<AudioStreamFailure?>((ref) {
  return ref.watch(audioHandlerProvider).loadFailureStream;
});

final smoothPositionProvider = StreamProvider<PositionData>((ref) {
  return ref.watch(audioHandlerProvider).smoothPositionStream;
});

final positionDataProvider = smoothPositionProvider;

final queueTracksProvider = StreamProvider<List<Track>>((ref) {
  return ref.watch(audioHandlerProvider).queueTracksStream;
});

final shuffleEnabledProvider = StreamProvider<bool>((ref) {
  return ref.watch(audioHandlerProvider).shuffleStream;
});

final loopModeProvider = StreamProvider<AppLoopMode>((ref) {
  return ref.watch(audioHandlerProvider).loopModeStream;
});

final playbackSpeedProvider = StreamProvider<double>((ref) {
  return ref.watch(audioHandlerProvider).speedStream;
});

final sleepTimerProvider = StreamProvider<SleepTimerState>((ref) {
  return ref.watch(audioHandlerProvider).sleepTimerStream;
});

/// Danh sách toàn bộ bài hát (AsyncNotifier theo yêu cầu tech stack)
class CatalogNotifier extends AsyncNotifier<List<Track>> {
  @override
  Future<List<Track>> build() async {
    return ref.watch(musicRepositoryProvider).getAllTracks();
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => ref.read(musicRepositoryProvider).getAllTracks(forceRefresh: true),
    );
  }
}

final catalogProvider = AsyncNotifierProvider<CatalogNotifier, List<Track>>(
  CatalogNotifier.new,
);

/// BXH nhạc thịnh hành theo mã quốc gia ('vn', 'us', 'kr', 'jp', 'gb')
final countryChartProvider = FutureProvider.family<List<Track>, String>((
  ref,
  countryCode,
) async {
  return ref.watch(musicRepositoryProvider).getCountryChart(countryCode);
});

typedef MixTrackData = ({bool isMix, bool loading, List<MixChapter> chapters});

final _mixCommentsProvider = FutureProvider.autoDispose
    .family<List<String>, String>(
      (ref, id) =>
          ref.watch(musicRepositoryProvider).fetchSoundCloudComments(id),
    );

final currentTrackMixProvider = Provider.autoDispose<MixTrackData>((ref) {
  final track = ref.watch(currentTrackProvider).valueOrNull;
  if (track == null) return (isMix: false, loading: false, chapters: const []);

  final described = MixChapterParser.parse(
    track.description,
    duration: track.duration,
  );
  if (!isMashupOrMixTrack(track, chapters: described)) {
    return (isMix: false, loading: false, chapters: const []);
  }
  if (described.length >= 2) {
    return (isMix: true, loading: false, chapters: described);
  }

  final id = _soundCloudTrackId(track);
  if (id != null) {
    final comments = ref.watch(_mixCommentsProvider(id));
    if (comments.isLoading) {
      return (isMix: true, loading: true, chapters: const []);
    }
    final chapters = MixChapterParser.fromComments(
      comments.valueOrNull ?? const [],
      duration: track.duration,
    );
    if (chapters.isNotEmpty) {
      return (isMix: true, loading: false, chapters: chapters);
    }
  }
  return (
    isMix: true,
    loading: false,
    chapters: described.isNotEmpty
        ? described
        : MixChapterParser.estimateFromTitle(
            track.title,
            duration: track.duration,
          ),
  );
});

String? _soundCloudTrackId(Track track) {
  if (track.source != 'SoundCloud') return null;
  final fromId = RegExp(r'^soundcloud_(\d+)$').firstMatch(track.id)?[1];
  if (fromId != null) return fromId;
  final transcoding = track.transcodingUrl ?? track.hlsTranscodingUrl;
  final resource = Uri.tryParse(
    transcoding ?? '',
  )?.pathSegments.skip(1).firstOrNull;
  return RegExp(
    r'^(?:soundcloud:tracks:)?(\d+)$',
  ).firstMatch(resource ?? '')?[1];
}

final lyricsServiceProvider = Provider<LyricsService>((ref) {
  final dio = ref.watch(dioProvider);
  return LyricsService(
    dio,
    aligner: LyricsAligner(
      dio,
      (query) => ref.read(musicRepositoryProvider).findRecordings(query),
    ),
  );
});

final lyricsProvider = FutureProvider.autoDispose
    .family<SongLyrics?, LyricsRequest>(
      (ref, request) => ref.watch(lyricsServiceProvider).load(request),
    );

/// Quản lý bài hát yêu thích
class FavoritesNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    return ref.watch(musicRepositoryProvider).getFavoriteIds();
  }

  Future<void> toggle(Track track) async {
    final repository = ref.read(musicRepositoryProvider);
    await repository.toggleFavorite(track.id);
    if (repository.getFavoriteIds().contains(track.id)) {
      await repository.rememberTrack(track);
    }
    state = repository.getFavoriteIds();
  }
}

final favoritesProvider = NotifierProvider<FavoritesNotifier, Set<String>>(
  FavoritesNotifier.new,
);

/// Quản lý lịch sử nghe gần đây
class RecentTracksNotifier extends Notifier<List<String>> {
  @override
  List<String> build() {
    return ref.watch(musicRepositoryProvider).getRecentTrackIds();
  }

  Future<void> recordPlay(Track track) async {
    final repository = ref.read(musicRepositoryProvider);
    await repository.addRecentTrack(track.id);
    await repository.rememberTrack(track);
    state = repository.getRecentTrackIds();
  }
}

final recentTracksProvider =
    NotifierProvider<RecentTracksNotifier, List<String>>(
      RecentTracksNotifier.new,
    );

/// Quản lý danh sách Playlist (Mặc định + Người dùng tạo)
class PlaylistsNotifier extends AsyncNotifier<List<Playlist>> {
  @override
  Future<List<Playlist>> build() async {
    ref.watch(catalogProvider);
    return ref.watch(musicRepositoryProvider).getAllPlaylists();
  }

  Future<void> createPlaylist(String name, {String description = ''}) async {
    await ref
        .read(musicRepositoryProvider)
        .createPlaylist(name, description: description);
    state = await AsyncValue.guard(
      () => ref.read(musicRepositoryProvider).getAllPlaylists(),
    );
  }

  Future<void> addTrack(String playlistId, Track track) async {
    final repository = ref.read(musicRepositoryProvider);
    await repository.addTrackToPlaylist(playlistId, track.id);
    await repository.rememberTrack(track);
    state = await AsyncValue.guard(
      () => ref.read(musicRepositoryProvider).getAllPlaylists(),
    );
  }
}

final playlistsProvider =
    AsyncNotifierProvider<PlaylistsNotifier, List<Playlist>>(
      PlaylistsNotifier.new,
    );
