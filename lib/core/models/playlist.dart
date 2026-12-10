import 'package:flutter/foundation.dart';

@immutable
class Playlist {
  final String id;
  final String name;
  final String description;
  final String coverUrl;
  final List<String> trackIds;
  final bool isUserCreated;

  const Playlist({
    required this.id,
    required this.name,
    this.description = '',
    required this.coverUrl,
    this.trackIds = const [],
    this.isUserCreated = false,
  });

  Playlist copyWith({
    String? id,
    String? name,
    String? description,
    String? coverUrl,
    List<String>? trackIds,
    bool? isUserCreated,
  }) {
    return Playlist(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      coverUrl: coverUrl ?? this.coverUrl,
      trackIds: trackIds ?? this.trackIds,
      isUserCreated: isUserCreated ?? this.isUserCreated,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'coverUrl': coverUrl,
      'trackIds': trackIds,
      'isUserCreated': isUserCreated,
    };
  }

  factory Playlist.fromJson(Map<String, dynamic> json) {
    return Playlist(
      id: json['id'] as String,
      name: json['name'] as String,
      description: json['description'] as String? ?? '',
      coverUrl: json['coverUrl'] as String? ?? '',
      trackIds: List<String>.from(json['trackIds'] as List<dynamic>? ?? []),
      isUserCreated: json['isUserCreated'] as bool? ?? false,
    );
  }
}
