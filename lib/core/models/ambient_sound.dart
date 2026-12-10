import 'package:flutter/foundation.dart';

@immutable
class AmbientSound {
  final String id;
  final String name;
  final String iconName;
  final String audioUrl;
  final bool isPlaying;
  final double volume;

  const AmbientSound({
    required this.id,
    required this.name,
    required this.iconName,
    required this.audioUrl,
    this.isPlaying = false,
    this.volume = 0.5,
  });

  AmbientSound copyWith({
    String? id,
    String? name,
    String? iconName,
    String? audioUrl,
    bool? isPlaying,
    double? volume,
  }) {
    return AmbientSound(
      id: id ?? this.id,
      name: name ?? this.name,
      iconName: iconName ?? this.iconName,
      audioUrl: audioUrl ?? this.audioUrl,
      isPlaying: isPlaying ?? this.isPlaying,
      volume: volume ?? this.volume,
    );
  }
}
