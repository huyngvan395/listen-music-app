import 'track.dart';

class ResolvedAudio {
  final Track track;
  final Uri url;
  final bool isHls;
  final Map<String, String> headers;

  const ResolvedAudio({
    required this.track,
    required this.url,
    this.isHls = false,
    this.headers = const {},
  });
}
