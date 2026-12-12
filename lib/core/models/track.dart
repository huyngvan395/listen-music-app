import 'package:flutter/foundation.dart';

import '../utils/vietnamese_normalizer.dart';

enum MusicGenre {
  vPop('V-Pop'),
  usUk('US-UK'),
  kPop('K-Pop'),
  indie('Indie'),
  ballad('Ballad'),
  rapHipHop('Rap/Hip-hop'),
  edm('EDM'),
  lofi('Lo-fi');

  final String label;
  const MusicGenre(this.label);

  static MusicGenre fromMetadata(String value, {MusicGenre fallback = usUk}) {
    final text = VietnameseNormalizer.normalize(value);
    if (RegExp(r'\b(lo fi|lofi|ambient)\b').hasMatch(text)) return lofi;
    if (RegExp(r'\b(indie|alternative)\b').hasMatch(text)) return indie;
    if (RegExp(r'\b(hip hop|hiphop|rap)\b').hasMatch(text)) return rapHipHop;
    if (RegExp(
      r'\b(electronic|edm|dance|remix|house|techno|dubstep)\b',
    ).hasMatch(text)) {
      return edm;
    }
    if (text.contains('ballad')) return ballad;
    if (text.contains('k pop')) return kPop;
    if (text.contains('v pop')) return vPop;
    return fallback;
  }

  List<MoodType> get moods => switch (this) {
    lofi => const [MoodType.focus, MoodType.sleep],
    indie || ballad => const [MoodType.reflective],
    rapHipHop || edm => const [MoodType.workout, MoodType.happy],
    _ => const [MoodType.happy],
  };
}

enum MoodType {
  happy('Vui vẻ', 'Năng lượng tích cực cho ngày mới'),
  focus('Tập trung', 'Âm nhạc không lời & Lo-fi giúp tập trung'),
  reflective('Suy tư', 'Giai điệu sâu lắng cho những phút trầm tư'),
  workout('Tập luyện', 'Nhịp điệu sôi động bùng nổ năng lượng'),
  sleep('Đi ngủ', 'Âm thanh êm dịu đưa bạn vào giấc ngủ');

  final String label;
  final String subtitle;
  const MoodType(this.label, this.subtitle);
}

@immutable
class Track {
  static final _mixKeywords = RegExp(
    r'\b(mix|non ?stop|mash ?up|lien khuc|tuyen tap|full [12] ?h)\b',
  );

  final String id;
  final String title;
  final String artist;
  final String album;
  final String coverUrl;
  final String audioUrl;
  final String? transcodingUrl;
  final String? hlsTranscodingUrl;
  final Duration duration;
  final MusicGenre genre;
  final List<MoodType> moods;
  final String? lrcLyrics;
  final String? description;
  final int playCount;
  final bool isTrendingVn;
  final bool isTrendingGlobal;
  final bool isViralSocial;
  final String? lofiCategory;
  final String countryCode;
  final String source;

  Uri? get audiusStream => source == 'Audius' && id.startsWith('audius_')
      ? audioUri(audioUrl)
      : null;

  bool get hasSoundCloudStream =>
      source == 'SoundCloud' &&
      (transcodingUrl != null || hlsTranscodingUrl != null);

  bool get hasStreamIdentity => hasSoundCloudStream || audiusStream != null;

  bool get isLongMix =>
      duration >= const Duration(minutes: 12) ||
      _mixKeywords.hasMatch(VietnameseNormalizer.normalize(title));

  (String, String) get recordingKey => (
    VietnameseNormalizer.normalize(title),
    VietnameseNormalizer.normalize(artist),
  );

  static Uri? audioUri(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty
        ? uri
        : null;
  }

  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.coverUrl,
    required this.audioUrl,
    this.transcodingUrl,
    this.hlsTranscodingUrl,
    required this.duration,
    required this.genre,
    this.moods = const [],
    this.lrcLyrics,
    this.description,
    this.playCount = 0,
    this.isTrendingVn = false,
    this.isTrendingGlobal = false,
    this.isViralSocial = false,
    this.lofiCategory,
    this.countryCode = 'GLOBAL',
    this.source = 'Audius',
  });

  Track copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? coverUrl,
    String? audioUrl,
    String? transcodingUrl,
    String? hlsTranscodingUrl,
    Duration? duration,
    MusicGenre? genre,
    List<MoodType>? moods,
    String? lrcLyrics,
    String? description,
    int? playCount,
    bool? isTrendingVn,
    bool? isTrendingGlobal,
    bool? isViralSocial,
    String? lofiCategory,
    String? countryCode,
    String? source,
  }) {
    return Track(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      coverUrl: coverUrl ?? this.coverUrl,
      audioUrl: audioUrl ?? this.audioUrl,
      transcodingUrl: transcodingUrl ?? this.transcodingUrl,
      hlsTranscodingUrl: hlsTranscodingUrl ?? this.hlsTranscodingUrl,
      duration: duration ?? this.duration,
      genre: genre ?? this.genre,
      moods: moods ?? this.moods,
      lrcLyrics: lrcLyrics ?? this.lrcLyrics,
      description: description ?? this.description,
      playCount: playCount ?? this.playCount,
      isTrendingVn: isTrendingVn ?? this.isTrendingVn,
      isTrendingGlobal: isTrendingGlobal ?? this.isTrendingGlobal,
      isViralSocial: isViralSocial ?? this.isViralSocial,
      lofiCategory: lofiCategory ?? this.lofiCategory,
      countryCode: countryCode ?? this.countryCode,
      source: source ?? this.source,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'coverUrl': coverUrl,
      'audioUrl': audioUrl,
      'transcodingUrl': transcodingUrl,
      'hlsTranscodingUrl': hlsTranscodingUrl,
      'durationMs': duration.inMilliseconds,
      'genre': genre.name,
      'moods': moods.map((m) => m.name).toList(),
      'lrcLyrics': lrcLyrics,
      'description': description,
      'playCount': playCount,
      'isTrendingVn': isTrendingVn,
      'isTrendingGlobal': isTrendingGlobal,
      'isViralSocial': isViralSocial,
      'lofiCategory': lofiCategory,
      'countryCode': countryCode,
      'source': source,
    };
  }

  factory Track.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final storedSource = json['source'] as String?;
    final source = switch (storedSource) {
      'SoundCloud' || 'Audius' => storedSource!,
      null when id.startsWith('audius_') => 'Audius',
      _ => 'Danh mục',
    };
    return Track(
      id: id,
      title: json['title'] as String,
      artist: json['artist'] as String,
      album: source == 'Danh mục' && json['album'] == storedSource
          ? 'Single'
          : json['album'] as String? ?? 'Single',
      coverUrl: json['coverUrl'] as String,
      audioUrl: source == 'Audius' && id.startsWith('audius_')
          ? json['audioUrl'] as String? ?? ''
          : '',
      transcodingUrl: json['transcodingUrl'] as String?,
      hlsTranscodingUrl: json['hlsTranscodingUrl'] as String?,
      duration: Duration(milliseconds: json['durationMs'] as int? ?? 0),
      genre: MusicGenre.values.firstWhere(
        (g) => g.name == json['genre'],
        orElse: () => MusicGenre.vPop,
      ),
      moods: (json['moods'] as List<dynamic>? ?? [])
          .map(
            (m) => MoodType.values.firstWhere(
              (e) => e.name == m,
              orElse: () => MoodType.happy,
            ),
          )
          .toList(),
      lrcLyrics: json['lrcLyrics'] as String?,
      description: json['description'] as String?,
      playCount: json['playCount'] as int? ?? 0,
      isTrendingVn: json['isTrendingVn'] as bool? ?? false,
      isTrendingGlobal: json['isTrendingGlobal'] as bool? ?? false,
      isViralSocial: json['isViralSocial'] as bool? ?? false,
      lofiCategory: json['lofiCategory'] as String?,
      countryCode: json['countryCode'] as String? ?? 'GLOBAL',
      source: source,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Track && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
