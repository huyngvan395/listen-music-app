import 'package:flutter/foundation.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/track.dart';
import '../utils/vietnamese_normalizer.dart';

class FullAudioResolver {
  static const _timeout = Duration(seconds: 8);

  Stream<Uri> findStreams(Track track) async* {
    if (kIsWeb) return;
    final youtube = YoutubeExplode();
    try {
      final videos = await youtube.search
          .search('${track.title} ${track.artist} official audio')
          .timeout(_timeout);
      for (final video in videos.where((v) => _matches(track, v)).take(3)) {
        try {
          final manifest = await youtube.videos.streamsClient
              .getManifest(video.id, requireWatchPage: false)
              .timeout(_timeout);
          if (manifest.audioOnly.isEmpty) continue;
          final mp4 = manifest.audioOnly.where(
            (stream) => stream.container == StreamContainer.mp4,
          );
          yield (mp4.isEmpty ? manifest.audioOnly : mp4)
              .withHighestBitrate()
              .url;
        } catch (_) {
          // Thử bản ghi phù hợp kế tiếp khi manifest hết hạn hoặc bị chặn.
        }
      }
    } catch (_) {
      // Nguồn có thể giới hạn truy cập hoặc tạm thời không phản hồi.
    } finally {
      youtube.close();
    }
  }

  bool _matches(Track track, Video video) {
    final title = VietnameseNormalizer.normalize(track.title);
    final artist = VietnameseNormalizer.normalize(track.artist);
    final videoTitle = VietnameseNormalizer.normalize(video.title);
    final channel = VietnameseNormalizer.normalize(video.author);
    final duration = video.duration;
    if (title.isEmpty || artist.isEmpty || duration == null) return false;
    if (!' $videoTitle '.contains(' $title ')) return false;
    if (!' $videoTitle $channel '.contains(' $artist ')) return false;

    const variants = [
      'cover',
      'karaoke',
      'reaction',
      'sped up',
      'slowed',
      'live',
      'remix',
    ];
    final isOtherVersion = variants.any(
      (word) =>
          ' $videoTitle '.contains(' $word ') &&
          !' $title '.contains(' $word '),
    );
    return !isOtherVersion && track.matchesDuration(duration);
  }
}
