// Cross-provider canonical models for cloud-synced Saved Albums and
// Followed Artists stored in Supabase (`public.saved_albums` and
// `public.followed_artists`).

String _normalizeIdentityPart(String raw) {
  return raw
      .toLowerCase()
      .replaceAll(
          RegExp(
              r'\s*\((?:deluxe|remaster(?:ed)?|original motion picture soundtrack|ost)[^)]*\)'),
          '')
      .replaceAll(RegExp(r'[^a-z0-9\p{L}\p{M}]+', unicode: true), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), '_');
}

class SavedAlbum {
  final String albumKey;
  final String provider;
  final String? externalId;
  final String title;
  final List<String> artists;
  final String? artworkUrl;
  final int? releaseYear;
  final DateTime createdAt;

  const SavedAlbum({
    required this.albumKey,
    required this.title,
    required this.artists,
    required this.createdAt,
    this.provider = 'youtube',
    this.externalId,
    this.artworkUrl,
    this.releaseYear,
  });

  /// Builds a deterministic cross-provider identity key so saving the same
  /// album from iTunes, YouTube, or MusicBrainz never creates duplicates.
  static String computeKey({
    required String title,
    required List<String> artists,
  }) {
    final normTitle = _normalizeIdentityPart(title);
    final normArtists = artists
        .map(_normalizeIdentityPart)
        .where((a) => a.isNotEmpty)
        .toList()
      ..sort();
    final artistPart = normArtists.isEmpty ? 'unknown' : normArtists.join('_');
    return 'alb_${normTitle}_$artistPart';
  }

  String get artistsDisplay =>
      artists.isEmpty ? 'Unknown Artist' : artists.join(', ');

  Map<String, dynamic> toJson() => {
        'album_key': albumKey,
        'provider': provider,
        'external_id': externalId,
        'title': title,
        'artists': artists,
        'artwork_url': artworkUrl,
        'release_year': releaseYear,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  Map<String, dynamic> toSupabaseRow(String userId) => {
        'user_id': userId,
        'album_key': albumKey,
        'provider': provider,
        'external_id': externalId,
        'title': title,
        'artists': artists,
        'artwork_url': artworkUrl,
        'release_year': releaseYear,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  factory SavedAlbum.fromJson(Map<String, dynamic> json) {
    final rawArtists = json['artists'];
    final artists = rawArtists is List
        ? rawArtists
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    final title = (json['title'] as String? ?? '').trim();
    final key = (json['album_key'] as String? ?? '').trim();
    return SavedAlbum(
      albumKey: key.isNotEmpty
          ? key
          : SavedAlbum.computeKey(title: title, artists: artists),
      provider: (json['provider'] as String? ?? 'youtube').trim(),
      externalId: json['external_id'] as String?,
      title: title,
      artists: artists,
      artworkUrl: json['artwork_url'] as String?,
      releaseYear: (json['release_year'] as num?)?.toInt(),
      createdAt:
          DateTime.tryParse(json['created_at'] as String? ?? '')?.toUtc() ??
              DateTime.now().toUtc(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SavedAlbum &&
          runtimeType == other.runtimeType &&
          albumKey == other.albumKey;

  @override
  int get hashCode => albumKey.hashCode;
}

class FollowedArtist {
  final String artistKey;
  final String provider;
  final String? externalId;
  final String name;
  final String? artworkUrl;
  final DateTime createdAt;

  const FollowedArtist({
    required this.artistKey,
    required this.name,
    required this.createdAt,
    this.provider = 'youtube',
    this.externalId,
    this.artworkUrl,
  });

  /// Builds a deterministic cross-provider identity key so following the same
  /// artist from different metadata providers never creates duplicates.
  static String computeKey(String name) {
    final norm = _normalizeIdentityPart(name);
    return 'art_${norm.isEmpty ? 'unknown' : norm}';
  }

  Map<String, dynamic> toJson() => {
        'artist_key': artistKey,
        'provider': provider,
        'external_id': externalId,
        'name': name,
        'artwork_url': artworkUrl,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  Map<String, dynamic> toSupabaseRow(String userId) => {
        'user_id': userId,
        'artist_key': artistKey,
        'provider': provider,
        'external_id': externalId,
        'name': name,
        'artwork_url': artworkUrl,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  factory FollowedArtist.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String? ?? '').trim();
    final key = (json['artist_key'] as String? ?? '').trim();
    return FollowedArtist(
      artistKey: key.isNotEmpty ? key : FollowedArtist.computeKey(name),
      provider: (json['provider'] as String? ?? 'youtube').trim(),
      externalId: json['external_id'] as String?,
      name: name,
      artworkUrl: json['artwork_url'] as String?,
      createdAt:
          DateTime.tryParse(json['created_at'] as String? ?? '')?.toUtc() ??
              DateTime.now().toUtc(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FollowedArtist &&
          runtimeType == other.runtimeType &&
          artistKey == other.artistKey;

  @override
  int get hashCode => artistKey.hashCode;
}
