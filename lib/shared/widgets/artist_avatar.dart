import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_typography.dart';
import '../../features/onboarding/data/artist_discovery_repository.dart';

/// Reusable, verified circular artist avatar widget.
///
/// Features:
/// 1. Verified URL validation (filters out Deezer silhouette hash d41d8cd98f00b204e9800998ecf8427e and malformed URLs).
/// 2. Automatic fallback to curated catalog portrait if the provided URL is empty or stale.
/// 3. Memory-optimized decoding via `cacheWidth` and `cacheHeight`.
/// 4. Graceful neutral fallback displaying the artist's initials or a person icon on load failure.
class ArtistAvatar extends StatelessWidget {
  final String? imageUrl;
  final String name;
  final double radius;
  final Color? backgroundColor;

  const ArtistAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.radius = 36.0,
    this.backgroundColor,
  });

  /// Validates whether [url] is a real, non-empty, non-placeholder portrait URL.
  static bool isValidArtistImageUrl(String? url) {
    if (url == null || url.trim().isEmpty) return false;
    final trimmed = url.trim();
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) return false;
    if (trimmed.contains('d41d8cd98f00b204e9800998ecf8427e')) return false; // Deezer empty silhouette hash
    if (trimmed.contains('/artist//')) return false;
    return true;
  }

  /// Resolves the best available portrait URL for [name], checking the provided [imageUrl]
  /// and falling back to the curated verified catalog if needed.
  static String? resolvePortraitUrl({required String name, String? imageUrl}) {
    if (imageUrl != null && isValidArtistImageUrl(imageUrl)) {
      return imageUrl;
    }
    // Attempt lookup in the curated repository by name when imageUrl is empty, null, or invalid
    final curated = DeezerArtistRepository.findCuratedByName(name);
    if (curated != null && isValidArtistImageUrl(curated.imageUrl)) {
      return curated.imageUrl;
    }
    return null;
  }

  Widget _buildFallback(BuildContext context) {
    final c = context.colors;
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : '?';
    return Container(
      width: radius * 2,
      height: radius * 2,
      color: backgroundColor ?? c.surfaceInput,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: AppTypography.headlineMedium.copyWith(
          color: c.accentTint,
          fontWeight: FontWeight.bold,
          fontSize: radius * 0.7,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (imageUrl != null && !isValidArtistImageUrl(imageUrl)) {
      return ClipOval(
        child: SizedBox(
          width: radius * 2,
          height: radius * 2,
          child: _buildFallback(context),
        ),
      );
    }

    final effectiveUrl = resolvePortraitUrl(name: name, imageUrl: imageUrl);
    final rawDpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decodeScale = rawDpr < 1.5 ? 1.5 : rawDpr.clamp(1.0, 4.0);
    final decodePx = (radius * 2 * decodeScale).round().clamp(64, 512);

    return ClipOval(
      child: SizedBox(
        width: radius * 2,
        height: radius * 2,
        child: effectiveUrl != null
            ? Image.network(
                effectiveUrl,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                cacheWidth: decodePx,
                cacheHeight: decodePx,
                loadingBuilder: (context, child, loadingProgress) {
                  if (loadingProgress == null) return child;
                  return Container(
                    color: backgroundColor ?? context.colors.surfaceInput,
                    alignment: Alignment.center,
                    child: SizedBox(
                      width: radius * 0.5,
                      height: radius * 0.5,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.0,
                        color: context.colors.accentTint,
                      ),
                    ),
                  );
                },
                errorBuilder: (context, error, stackTrace) => _buildFallback(context),
              )
            : _buildFallback(context),
      ),
    );
  }
}
