import 'package:flutter/foundation.dart';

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
  final String id;
  final String title;
  final String artist;
  final String album;
  final String coverUrl;
  final String audioUrl;
  final String? videoId;
  final Duration duration;
  final MusicGenre genre;
  final List<MoodType> moods;
  final String? lrcLyrics;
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

  bool get hasStreamIdentity => videoId != null || audiusStream != null;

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
    this.videoId,
    required this.duration,
    required this.genre,
    this.moods = const [],
    this.lrcLyrics,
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
    String? videoId,
    Duration? duration,
    MusicGenre? genre,
    List<MoodType>? moods,
    String? lrcLyrics,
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
      videoId: videoId ?? this.videoId,
      duration: duration ?? this.duration,
      genre: genre ?? this.genre,
      moods: moods ?? this.moods,
      lrcLyrics: lrcLyrics ?? this.lrcLyrics,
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
      'videoId': videoId,
      'durationMs': duration.inMilliseconds,
      'genre': genre.name,
      'moods': moods.map((m) => m.name).toList(),
      'lrcLyrics': lrcLyrics,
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
    final source = json['source'] as String? ?? 'Audius';
    return Track(
      id: id,
      title: json['title'] as String,
      artist: json['artist'] as String,
      album: json['album'] as String? ?? 'Single',
      coverUrl: json['coverUrl'] as String,
      audioUrl: source == 'Audius' && id.startsWith('audius_')
          ? json['audioUrl'] as String? ?? ''
          : '',
      videoId: json['videoId'] as String?,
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
