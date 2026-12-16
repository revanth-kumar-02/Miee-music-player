/// Summary of an artist stored inside the user's profile and preferences.
class ArtistSummary {
  final String id;
  final String name;
  final String imageUrl;
  final List<String> languages;

  const ArtistSummary({
    required this.id,
    required this.name,
    required this.imageUrl,
    this.languages = const [],
  });

  /// Returns a familiar, compact display name suitable for tight UI elements like headers and selector pills.
  /// For example, "Anirudh Ravichander" -> "Anirudh", while keeping canonical name unchanged.
  String get shortDisplayName => getShortDisplayName(name);

  static String getShortDisplayName(String canonicalName) {
    final clean = canonicalName.trim();
    const knownShortNames = {
      'Anirudh Ravichander': 'Anirudh',
      'S. P. Balasubrahmanyam': 'SPB',
      'Yuvan Shankar Raja': 'Yuvan',
      'Harris Jayaraj': 'Harris',
      'G. V. Prakash Kumar': 'GV Prakash',
      'Hiphop Tamizha': 'Hiphop Tamizha',
      'A. R. Rahman': 'A. R. Rahman',
    };
    if (knownShortNames.containsKey(clean)) {
      return knownShortNames[clean]!;
    }
    for (final entry in knownShortNames.entries) {
      if (entry.key.toLowerCase() == clean.toLowerCase()) {
        return entry.value;
      }
    }
    return clean;
  }

  factory ArtistSummary.fromMap(Map<String, dynamic> map) {
    final rawLangs = map['languages'] as List<dynamic>? ?? [];
    return ArtistSummary(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? 'Unknown Artist',
      imageUrl: map['imageUrl'] as String? ?? '',
      languages: rawLangs.map((e) => e.toString()).toList(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'imageUrl': imageUrl,
      if (languages.isNotEmpty) 'languages': languages,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ArtistSummary && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

/// Detailed artist entity returned by discovery and search.
class ArtistModel {
  final String id;
  final String name;
  final String imageUrl;
  final int fanCount;
  final List<String> genres;
  final List<String> languages;
  final String? bio;
  final String? provider;
  final String? entityType;
  final String? country;
  final bool verified;
  final Map<String, String> alternateProviderIds;

  const ArtistModel({
    required this.id,
    required this.name,
    required this.imageUrl,
    this.fanCount = 0,
    this.genres = const [],
    this.languages = const [],
    this.bio,
    this.provider,
    this.entityType,
    this.country,
    this.verified = false,
    this.alternateProviderIds = const {},
  });

  /// Canonical provider name inferred from [provider] or [id] prefix.
  String get resolvedProvider {
    if (provider != null && provider!.trim().isNotEmpty) {
      return provider!.trim().toLowerCase();
    }
    if (id.startsWith('mb_')) return 'musicbrainz';
    if (id.startsWith('itunes_')) return 'itunes';
    if (id.startsWith('UC') && id.length >= 20) return 'youtube';
    if (id.startsWith('local_')) return 'local';
    if (int.tryParse(id) != null) return 'deezer';
    return 'unknown';
  }

  ArtistModel copyWith({
    String? id,
    String? name,
    String? imageUrl,
    int? fanCount,
    List<String>? genres,
    List<String>? languages,
    String? bio,
    String? provider,
    String? entityType,
    String? country,
    bool? verified,
    Map<String, String>? alternateProviderIds,
  }) {
    return ArtistModel(
      id: id ?? this.id,
      name: name ?? this.name,
      imageUrl: imageUrl ?? this.imageUrl,
      fanCount: fanCount ?? this.fanCount,
      genres: genres ?? this.genres,
      languages: languages ?? this.languages,
      bio: bio ?? this.bio,
      provider: provider ?? this.provider,
      entityType: entityType ?? this.entityType,
      country: country ?? this.country,
      verified: verified ?? this.verified,
      alternateProviderIds: alternateProviderIds ?? this.alternateProviderIds,
    );
  }

  String get shortDisplayName => ArtistSummary.getShortDisplayName(name);

  /// Normalizes a single language label for exact case-insensitive matching.
  static String normalizeLanguage(String language) =>
      language.trim().toLowerCase();

  bool matchesLanguage(String language) {
    final target = normalizeLanguage(language);
    if (target.isEmpty) return false;
    if (target == 'all') return true;
    return languages.any((l) {
      final norm = normalizeLanguage(l);
      return norm.isNotEmpty && norm == target;
    });
  }

  bool get hasValidImage {
    if (imageUrl.isEmpty || !imageUrl.startsWith('http')) return false;
    if (imageUrl.contains('d41d8cd98f00b204e9800998ecf8427e')) return false;
    if (imageUrl.contains('/artist//')) return false;
    return true;
  }

  ArtistSummary toSummary() => ArtistSummary(
        id: id,
        name: name,
        imageUrl: imageUrl,
        languages: languages,
      );

  factory ArtistModel.fromDeezer(
    Map<String, dynamic> json, {
    List<String> languages = const [],
  }) {
    final id = (json['id'] ?? '').toString();
    final name = json['name'] as String? ?? 'Unknown Artist';
    String img = json['picture_big'] as String? ?? '';
    if (img.isEmpty) img = json['picture_medium'] as String? ?? '';
    if (img.isEmpty) img = json['picture'] as String? ?? '';

    if (img.contains('d41d8cd98f00b204e9800998ecf8427e') || img.contains('/artist//')) {
      img = '';
    }

    return ArtistModel(
      id: id,
      name: name,
      imageUrl: img,
      fanCount: (json['nb_fan'] as num?)?.toInt() ?? 0,
      languages: languages,
      provider: 'deezer',
      entityType: 'Artist',
      verified: (json['nb_fan'] as num?)?.toInt() != null && (json['nb_fan'] as num).toInt() > 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ArtistModel && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
