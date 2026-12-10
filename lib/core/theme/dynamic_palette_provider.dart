import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:palette_generator/palette_generator.dart';

import '../audio/player_providers.dart';
import 'app_theme.dart';

@immutable
class DynamicPaletteColors {
  final Color primary;
  final Color secondary;
  final Color backgroundTop;
  final Color backgroundBottom;

  const DynamicPaletteColors({
    required this.primary,
    required this.secondary,
    required this.backgroundTop,
    required this.backgroundBottom,
  });

  static const DynamicPaletteColors fallback = DynamicPaletteColors(
    primary: AppTheme.primary,
    secondary: AppTheme.secondary,
    backgroundTop: Color(0xFF1E1B4B),
    backgroundBottom: AppTheme.background,
  );
}

final dynamicPaletteProvider = FutureProvider<DynamicPaletteColors>((ref) async {
  final track = ref.watch(currentTrackProvider).valueOrNull;
  if (track == null || track.coverUrl.isEmpty) {
    return DynamicPaletteColors.fallback;
  }

  try {
    final palette = await PaletteGenerator.fromImageProvider(
      CachedNetworkImageProvider(track.coverUrl),
      size: const Size(120, 120),
      maximumColorCount: 12,
    );

    final dominant =
        palette.darkVibrantColor?.color ??
        palette.dominantColor?.color ??
        AppTheme.primary;
    final accent =
        palette.vibrantColor?.color ??
        palette.lightVibrantColor?.color ??
        AppTheme.secondary;

    return DynamicPaletteColors(
      primary: accent,
      secondary: dominant,
      backgroundTop: Color.lerp(dominant, Colors.black, 0.35) ?? dominant,
      backgroundBottom: AppTheme.background,
    );
  } catch (_) {
    return DynamicPaletteColors.fallback;
  }
});
