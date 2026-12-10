import 'dart:async';

import 'package:youtube_explode_dart/youtube_explode_dart.dart';

/// Singleton resolver trích xuất luồng âm thanh trọn bài từ YouTube (Lazy Resolution).
/// Chỉ chạy khi người dùng bấm phát bài hát và lưu cache trong bộ nhớ.
class FullAudioResolver {
  FullAudioResolver._internal();

  static final FullAudioResolver instance = FullAudioResolver._internal();

  final YoutubeExplode _yt = YoutubeExplode();
  final Map<String, String> _cache = {};

  /// Tìm và trích xuất URL luồng âm thanh có bitrate cao nhất cho [title] & [artist].
  /// Trả về `null` nếu có lỗi hoặc vượt quá 8 giây để fallback về previewUrl.
  Future<String?> resolveFullAudioUrl(String title, String artist) async {
    final cacheKey = '${title.trim().toLowerCase()}__${artist.trim().toLowerCase()}';
    final cached = _cache[cacheKey];
    if (cached != null && cached.isNotEmpty) {
      return cached;
    }

    try {
      final query = '$title $artist official audio';
      final searchList = await _yt.search
          .search(query)
          .timeout(const Duration(seconds: 8));

      if (searchList.isEmpty) return null;

      final videoId = searchList.first.id;
      final manifest = await _yt.videos.streamsClient
          .getManifest(videoId)
          .timeout(const Duration(seconds: 8));

      if (manifest.audioOnly.isEmpty) return null;

      final bestAudio = manifest.audioOnly.withHighestBitrate();
      final url = bestAudio.url.toString();
      if (url.isEmpty) return null;

      _cache[cacheKey] = url;
      return url;
    } catch (_) {
      // Fallback an toàn về previewUrl 30s nếu lỗi mạng hoặc timeout
      return null;
    }
  }

  void dispose() {
    _yt.close();
  }
}
