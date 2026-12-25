import 'dart:math';

import '../models/resolved_audio.dart';
import '../models/track.dart';
import '../utils/vietnamese_normalizer.dart';
import 'audius_service.dart';
import 'soundcloud_service.dart';

class FullAudioResolver {
  final SoundCloudService _soundCloud;
  final AudiusService _audius;
  ({String id, Future<Track?> match})? _preloadedMatch;

  FullAudioResolver(this._soundCloud, this._audius);

  Future<void> preload(Track track) async {
    if (track.hasStreamIdentity) return;
    final pending = _preloadedMatch;
    if (pending?.id == track.id) return;

    final match = _matchLegacyTrack(track);
    _preloadedMatch = (id: track.id, match: match);
    try {
      await match;
    } catch (_) {
      if (identical(_preloadedMatch?.match, match)) _preloadedMatch = null;
    }
  }

  Stream<ResolvedAudio> resolve(Track track) async* {
    if (track.audiusStream != null) {
      await for (final url in _audius.streamUrls(track)) {
        yield ResolvedAudio(track: track, url: url);
      }
      return;
    }

    final pending = _preloadedMatch;
    if (pending?.id == track.id) _preloadedMatch = null;
    final playable = track.hasSoundCloudStream
        ? track
        : await (pending?.id == track.id
              ? pending!.match
              : _matchLegacyTrack(track));
    if (playable == null) return;
    AudioStreamFailure? failure;
    for (final (endpoint, isHls) in [
      (playable.transcodingUrl, false),
      (playable.hlsTranscodingUrl, true),
    ]) {
      final uri = endpoint == null ? null : Track.audioUri(endpoint);
      if (uri == null) continue;
      try {
        final url = await _soundCloud.resolveStreamUrl(uri);
        yield ResolvedAudio(track: playable, url: url, isHls: isHls);
      } catch (error) {
        failure = AudioStreamFailure.from(error);
      }
    }
    if (failure != null) throw failure;
  }

  Future<Track?> _matchLegacyTrack(Track track) async {
    final query = '${track.title} ${track.artist}'.trim();
    final normalizedQuery = VietnameseNormalizer.normalize(query);
    final page = await _soundCloud.searchTracks(
      query,
      fallbackGenre: track.genre,
    );
    var found = _closestMatch(track, page.tracks);
    if (found == null && normalizedQuery != query.toLowerCase()) {
      final fallback = await _soundCloud.searchTracks(
        normalizedQuery,
        fallbackGenre: track.genre,
      );
      found = _closestMatch(track, fallback.tracks);
    }
    return found == null
        ? null
        : track.copyWith(
            source: found.source,
            transcodingUrl: found.transcodingUrl,
            hlsTranscodingUrl: found.hlsTranscodingUrl,
            waveformUrl: found.waveformUrl,
            duration: found.duration,
            description: found.description,
            coverUrl: found.coverUrl.isEmpty ? track.coverUrl : found.coverUrl,
          );
  }

  Track? _closestMatch(Track track, List<Track> candidates) {
    final artist = VietnameseNormalizer.normalize(track.artist);
    final title = VietnameseNormalizer.normalize(track.title);
    var best = 0.0;
    Track? match;
    for (final candidate in candidates) {
      final candidateTitle = VietnameseNormalizer.normalize(candidate.title);
      final titleScore = VietnameseNormalizer.matchScore(title, candidateTitle);
      final artistScore = ' $candidateTitle '.contains(' $artist ')
          ? 1.0
          : VietnameseNormalizer.matchScore(artist, candidate.artist);
      final seconds = track.duration.inSeconds;
      final difference = (candidate.duration.inSeconds - seconds).abs();
      final tolerance = max(20, seconds * 0.2);
      if (titleScore < 0.8 ||
          artistScore < 0.8 ||
          (seconds > 0 && difference > tolerance)) {
        continue;
      }
      final score =
          titleScore * 2 +
          artistScore +
          (seconds > 0 ? 1 - difference / tolerance : 0);
      if (score > best) {
        best = score;
        match = candidate;
      }
    }
    return match;
  }
}
