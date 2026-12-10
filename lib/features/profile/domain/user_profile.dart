import '../../onboarding/domain/artist_model.dart';

/// Represents a persistent cloud user profile.
class UserProfile {
  final String uid;
  final String displayName;
  final String? username;
  final String email;
  final String? avatarUrl;
  final bool onboardingCompleted;
  final List<String> selectedArtistIds;
  final List<ArtistSummary> selectedArtists;
  final List<String> preferredLanguages;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int schemaVersion;

  const UserProfile({
    required this.uid,
    required this.displayName,
    this.username,
    required this.email,
    this.avatarUrl,
    this.onboardingCompleted = false,
    this.selectedArtistIds = const [],
    this.selectedArtists = const [],
    this.preferredLanguages = const [],
    required this.createdAt,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  factory UserProfile.initial({
    required String uid,
    required String email,
    required String displayName,
    String? username,
  }) {
    final now = DateTime.now();
    return UserProfile(
      uid: uid,
      displayName: displayName.trim().isNotEmpty ? displayName.trim() : 'Miee Listener',
      username: username ?? displayName.toLowerCase().replaceAll(RegExp(r'\s+'), '_'),
      email: email,
      onboardingCompleted: false,
      selectedArtistIds: const [],
      selectedArtists: const [],
      preferredLanguages: const [],
      createdAt: now,
      updatedAt: now,
    );
  }

  factory UserProfile.fromMap(String uid, Map<String, dynamic> data) {
    DateTime parseDate(dynamic val) {
      if (val == null) return DateTime.now();
      if (val is DateTime) return val;
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      // Handle Firestore Timestamp dynamically
      try {
        final dynamic ts = val;
        return ts.toDate() as DateTime;
      } catch (_) {
        return DateTime.now();
      }
    }

    final rawArtists = data['selectedArtists'] as List<dynamic>? ?? [];
    final artists = rawArtists
        .map((a) => ArtistSummary.fromMap(Map<String, dynamic>.from(a as Map)))
        .toList();

    final rawIds = data['selectedArtistIds'] as List<dynamic>? ?? [];
    final ids = rawIds.map((e) => e.toString()).toList();

    final rawLangs = data['preferredLanguages'] as List<dynamic>? ?? [];
    final langs = rawLangs.map((e) => e.toString()).toList();

    return UserProfile(
      uid: uid,
      displayName: data['displayName'] as String? ?? 'Miee Listener',
      username: (data['username'] ?? data['user_name']) as String?,
      email: data['email'] as String? ?? '',
      avatarUrl: data['avatarUrl'] as String?,
      onboardingCompleted: data['onboardingCompleted'] as bool? ?? false,
      selectedArtistIds: ids,
      selectedArtists: artists,
      preferredLanguages: langs,
      createdAt: parseDate(data['createdAt']),
      updatedAt: parseDate(data['updatedAt']),
      schemaVersion: (data['schemaVersion'] as num?)?.toInt() ?? 1,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'displayName': displayName,
      'username': username,
      'email': email,
      'avatarUrl': avatarUrl,
      'onboardingCompleted': onboardingCompleted,
      'selectedArtistIds': selectedArtistIds,
      'selectedArtists': selectedArtists.map((a) => a.toMap()).toList(),
      'preferredLanguages': preferredLanguages,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'schemaVersion': schemaVersion,
    };
  }

  UserProfile copyWith({
    String? displayName,
    String? username,
    String? email,
    String? avatarUrl,
    bool clearAvatarUrl = false,
    bool? onboardingCompleted,
    List<String>? selectedArtistIds,
    List<ArtistSummary>? selectedArtists,
    List<String>? preferredLanguages,
    DateTime? updatedAt,
  }) {
    return UserProfile(
      uid: uid,
      displayName: displayName ?? this.displayName,
      username: username ?? this.username,
      email: email ?? this.email,
      avatarUrl: clearAvatarUrl ? null : (avatarUrl ?? this.avatarUrl),
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      selectedArtistIds: selectedArtistIds ?? this.selectedArtistIds,
      selectedArtists: selectedArtists ?? this.selectedArtists,
      preferredLanguages: preferredLanguages ?? this.preferredLanguages,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
      schemaVersion: schemaVersion,
    );
  }
}
