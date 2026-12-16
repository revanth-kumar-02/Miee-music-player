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
  final int? monthlyListeners;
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
    this.monthlyListeners,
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
    int? monthlyListeners,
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
      monthlyListeners: monthlyListeners ?? this.monthlyListeners,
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

  /// Formats a verified [monthlyListeners] count (e.g. `8.8M monthly listeners`, `650K monthly listeners`).
  /// Returns `null` when unavailable (`null` or `<= 0`).
  static String? formatMonthlyListeners(int? count) {
    if (count == null || count <= 0) return null;
    if (count >= 1000000) {
      final rounded = (count / 100000.0).round() / 10.0;
      final label = rounded % 1 == 0
          ? rounded.toStringAsFixed(0)
          : rounded.toStringAsFixed(1);
      return '${label}M monthly listeners';
    }
    if (count >= 1000) {
      final k = (count / 1000.0).round();
      if (k >= 1000) {
        return '1M monthly listeners';
      }
      return '${k}K monthly listeners';
    }
    return '$count monthly listeners';
  }

  String? get formattedMonthlyListeners =>
      formatMonthlyListeners(monthlyListeners);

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
      monthlyListeners: (json['monthlyListeners'] as num?)?.toInt(),
      languages: languages,
      provider: 'deezer',
      entityType: 'Artist',
      verified: (json['nb_fan'] as num?)?.toInt() != null && (json['nb_fan'] as num).toInt() > 0,
    );
  }

  factory ArtistModel.fromJson(Map<String, dynamic> json) {
    final rawGenres = json['genres'] as List<dynamic>? ?? const [];
    final rawLanguages = json['languages'] as List<dynamic>? ?? const [];
    final rawAlt = json['alternateProviderIds'] as Map<String, dynamic>? ?? const {};
    return ArtistModel(
      id: (json['id'] ?? '').toString(),
      name: json['name'] as String? ?? 'Unknown Artist',
      imageUrl: json['imageUrl'] as String? ?? '',
      fanCount: (json['fanCount'] as num?)?.toInt() ?? 0,
      monthlyListeners: (json['monthlyListeners'] as num?)?.toInt(),
      genres: rawGenres.map((e) => e.toString()).toList(),
      languages: rawLanguages.map((e) => e.toString()).toList(),
      bio: json['bio'] as String?,
      provider: json['provider'] as String?,
      entityType: json['entityType'] as String?,
      country: json['country'] as String?,
      verified: json['verified'] as bool? ?? false,
      alternateProviderIds: rawAlt.map((k, v) => MapEntry(k, v.toString())),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'imageUrl': imageUrl,
      'fanCount': fanCount,
      if (monthlyListeners != null) 'monthlyListeners': monthlyListeners,
      if (genres.isNotEmpty) 'genres': genres,
      if (languages.isNotEmpty) 'languages': languages,
      if (bio != null) 'bio': bio,
      if (provider != null) 'provider': provider,
      if (entityType != null) 'entityType': entityType,
      if (country != null) 'country': country,
      if (verified) 'verified': verified,
      if (alternateProviderIds.isNotEmpty)
        'alternateProviderIds': alternateProviderIds,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ArtistModel && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
