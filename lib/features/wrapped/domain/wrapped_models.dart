import 'package:flutter/material.dart';
import '../../../shared/models/music_item.dart';

/// Represents a single ranked song in Miee Wrapped.
class WrappedTrackItem {
  final int rank;
  final String trackId;
  final String title;
  final String artist;
  final String? imageUrl;
  final int playCount;
  final int totalMinutes;
  final bool isFavorited;
  final MusicItem? musicItem; // For direct playback queue creation

  const WrappedTrackItem({
    required this.rank,
    required this.trackId,
    required this.title,
    required this.artist,
    this.imageUrl,
    required this.playCount,
    required this.totalMinutes,
    this.isFavorited = false,
    this.musicItem,
  });

  Map<String, dynamic> toJson() => {
        'rank': rank,
        'trackId': trackId,
        'title': title,
        'artist': artist,
        'imageUrl': imageUrl,
        'playCount': playCount,
        'totalMinutes': totalMinutes,
        'isFavorited': isFavorited,
      };

  factory WrappedTrackItem.fromJson(Map<String, dynamic> json) =>
      WrappedTrackItem(
        rank: (json['rank'] as num?)?.toInt() ?? 1,
        trackId: (json['trackId'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        artist: (json['artist'] ?? '').toString(),
        imageUrl: json['imageUrl']?.toString(),
        playCount: (json['playCount'] as num?)?.toInt() ?? 0,
        totalMinutes: (json['totalMinutes'] as num?)?.toInt() ?? 0,
        isFavorited: json['isFavorited'] as bool? ?? false,
      );
}

/// Represents a single ranked artist in Miee Wrapped.
class WrappedArtistItem {
  final int rank;
  final String name;
  final int playCount;
  final int songsCount;
  final double totalHours;
  final String? imageUrl;
  final String quote;

  const WrappedArtistItem({
    required this.rank,
    required this.name,
    required this.playCount,
    required this.songsCount,
    required this.totalHours,
    this.imageUrl,
    required this.quote,
  });

  Map<String, dynamic> toJson() => {
        'rank': rank,
        'name': name,
        'playCount': playCount,
        'songsCount': songsCount,
        'totalHours': totalHours,
        'imageUrl': imageUrl,
        'quote': quote,
      };

  factory WrappedArtistItem.fromJson(Map<String, dynamic> json) =>
      WrappedArtistItem(
        rank: (json['rank'] as num?)?.toInt() ?? 1,
        name: (json['name'] ?? '').toString(),
        playCount: (json['playCount'] as num?)?.toInt() ?? 0,
        songsCount: (json['songsCount'] as num?)?.toInt() ?? 0,
        totalHours: (json['totalHours'] as num?)?.toDouble() ?? 0.0,
        imageUrl: json['imageUrl']?.toString(),
        quote: (json['quote'] ?? '').toString(),
      );
}

/// Represents the top album in Miee Wrapped.
class WrappedAlbumItem {
  final String title;
  final String artist;
  final int playCount;
  final double totalHours;
  final String? artworkUrl;
  final String quote;

  const WrappedAlbumItem({
    required this.title,
    required this.artist,
    required this.playCount,
    required this.totalHours,
    this.artworkUrl,
    required this.quote,
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        'playCount': playCount,
        'totalHours': totalHours,
        'artworkUrl': artworkUrl,
        'quote': quote,
      };

  factory WrappedAlbumItem.fromJson(Map<String, dynamic> json) =>
      WrappedAlbumItem(
        title: (json['title'] ?? '').toString(),
        artist: (json['artist'] ?? '').toString(),
        playCount: (json['playCount'] as num?)?.toInt() ?? 0,
        totalHours: (json['totalHours'] as num?)?.toDouble() ?? 0.0,
        artworkUrl: json['artworkUrl']?.toString(),
        quote: (json['quote'] ?? '').toString(),
      );
}

/// Milestone event for the Music Timeline slide (Slide 7).
class WrappedTimelineMilestone {
  final String monthLabel; // e.g. "Jan", "Apr", "Jul", "Oct"
  final String title;
  final String description;
  final String? imageUrl;

  const WrappedTimelineMilestone({
    required this.monthLabel,
    required this.title,
    required this.description,
    this.imageUrl,
  });
}

/// Language distribution item for Music Without Borders (Slide 8).
class WrappedLanguageItem {
  final String name;
  final int percentage;
  final Color color;

  const WrappedLanguageItem({
    required this.name,
    required this.percentage,
    required this.color,
  });
}

/// Listening context / time pattern item (Slide 9).
class WrappedContextItem {
  final String label;
  final String subLabel;
  final int percentage;
  final IconData icon;

  const WrappedContextItem({
    required this.label,
    required this.subLabel,
    required this.percentage,
    required this.icon,
  });
}

/// Personality archetype inferred from listening time distribution and diversity.
class ListeningArchetype {
  final String id;
  final String title;
  final String description;
  final List<String> tags;
  final IconData icon;
  final Color primaryColor;
  final Color secondaryColor;

  const ListeningArchetype({
    required this.id,
    required this.title,
    required this.description,
    required this.tags,
    required this.icon,
    required this.primaryColor,
    required this.secondaryColor,
  });

  static const List<ListeningArchetype> allArchetypes = [
    ListeningArchetype(
      id: 'midnight',
      title: 'The Midnight Listener',
      description: 'You find your peace in the quiet hours, with music that keeps you company.',
      tags: ['Late Night Vibes', 'Emotional Tracks', 'Consistent Listener'],
      icon: Icons.nightlight_round,
      primaryColor: Color(0xFFC87D6B), // Terracotta
      secondaryColor: Color(0xFF7D9D8B), // Soft Sage
    ),
    ListeningArchetype(
      id: 'explorer',
      title: 'The Explorer',
      description: 'Your appetite for sound has no boundaries. You roam freely across moods, cultures, and continents.',
      tags: ['Global Sounds', 'Endless Curiosity', 'Genre Hopper'],
      icon: Icons.explore_rounded,
      primaryColor: Color(0xFF7D9D8B),
      secondaryColor: Color(0xFFC87D6B),
    ),
    ListeningArchetype(
      id: 'repeat',
      title: 'The Repeat Listener',
      description: 'When you find a song you love, you live inside it until the melody becomes part of your soul.',
      tags: ['Deep Devotion', 'Infinite Loop', 'Loyal Listener'],
      icon: Icons.repeat_rounded,
      primaryColor: Color(0xFFD78D9B),
      secondaryColor: Color(0xFFE9C9B7),
    ),
    ListeningArchetype(
      id: 'curator',
      title: 'The Mood Curator',
      description: 'Every moment has a dedicated soundtrack. You craft emotional resonance through every playlist.',
      tags: ['Vibe Architect', 'Sunset Melodies', 'Acoustic Soul'],
      icon: Icons.filter_vintage_rounded,
      primaryColor: Color(0xFFE9C9B7),
      secondaryColor: Color(0xFF7D9D8B),
    ),
    ListeningArchetype(
      id: 'loyalist',
      title: 'The Album Loyalist',
      description: 'You appreciate music as a complete body of work, listening from start to finish as the artist intended.',
      tags: ['Front to Back', 'Sonic Purist', 'Vinyl Spirit'],
      icon: Icons.album_rounded,
      primaryColor: Color(0xFF3A252B),
      secondaryColor: Color(0xFFD78D9B),
    ),
    ListeningArchetype(
      id: 'newcomer',
      title: 'The Musical Newcomer',
      description: 'Your listening journey has just begun. As you explore more music, Miee will uncover your true musical personality.',
      tags: ['First Notes', 'Fresh Queue', 'Curious Ear'],
      icon: Icons.auto_awesome_rounded,
      primaryColor: Color(0xFF7D9D8B),
      secondaryColor: Color(0xFFC87D6B),
    ),
  ];
}

/// Complete aggregated statistical summary for Miee Wrapped across all 10 reference slides.
class WrappedSummary {
  final int year;
  final String timeframeLabel;
  final int totalMinutes;
  final double totalHours;
  final int totalTracks;
  final int totalArtists;
  final int totalAlbums;
  final int longestStreakDays;
  final int totalLanguages;
  final List<WrappedTrackItem> topTracks;
  final WrappedArtistItem? topArtist;
  final WrappedAlbumItem? topAlbum;
  final List<WrappedTimelineMilestone> timelineMilestones;
  final List<WrappedLanguageItem> languages;
  final List<WrappedContextItem> listeningContexts;
  final ListeningArchetype archetype;
  final int peakHour;
  final String peakHourLabel;
  final String peakDayName;
  final DateTime? topDay;
  final int topDayTrackCount;
  final bool isSampleData;
  final bool hasSufficientHistory;
  final int anniversaryYear;
  final bool isPreliminary;
  final bool isFinalized;

  const WrappedSummary({
    required this.year,
    required this.timeframeLabel,
    required this.totalMinutes,
    required this.totalHours,
    required this.totalTracks,
    required this.totalArtists,
    required this.totalAlbums,
    required this.longestStreakDays,
    required this.totalLanguages,
    required this.topTracks,
    this.topArtist,
    this.topAlbum,
    required this.timelineMilestones,
    required this.languages,
    required this.listeningContexts,
    required this.archetype,
    required this.peakHour,
    required this.peakHourLabel,
    required this.peakDayName,
    this.topDay,
    required this.topDayTrackCount,
    required this.isSampleData,
    required this.hasSufficientHistory,
    this.anniversaryYear = 1,
    this.isPreliminary = false,
    this.isFinalized = false,
  });

  WrappedTrackItem? get topTrack => topTracks.isNotEmpty ? topTracks.first : null;

  Map<String, dynamic> toJson() => {
        'year': year,
        'timeframeLabel': timeframeLabel,
        'totalMinutes': totalMinutes,
        'totalHours': totalHours,
        'totalTracks': totalTracks,
        'totalArtists': totalArtists,
        'totalAlbums': totalAlbums,
        'longestStreakDays': longestStreakDays,
        'totalLanguages': totalLanguages,
        'topTracks': topTracks.map((t) => t.toJson()).toList(),
        'topArtist': topArtist?.toJson(),
        'topAlbum': topAlbum?.toJson(),
        'timelineMilestones': timelineMilestones
            .map((m) => {
                  'monthLabel': m.monthLabel,
                  'title': m.title,
                  'description': m.description,
                  'imageUrl': m.imageUrl,
                })
            .toList(),
        'languages': languages
            .map((l) => {
                  'name': l.name,
                  'percentage': l.percentage,
                  'color': l.color.toARGB32(),
                })
            .toList(),
        'listeningContexts': listeningContexts
            .map((c) => {
                  'label': c.label,
                  'subLabel': c.subLabel,
                  'percentage': c.percentage,
                })
            .toList(),
        'archetypeId': archetype.id,
        'peakHour': peakHour,
        'peakHourLabel': peakHourLabel,
        'peakDayName': peakDayName,
        'topDay': topDay?.toUtc().toIso8601String(),
        'topDayTrackCount': topDayTrackCount,
        'isSampleData': isSampleData,
        'hasSufficientHistory': hasSufficientHistory,
        'isPreliminary': isPreliminary,
        'isFinalized': isFinalized,
      };

  factory WrappedSummary.fromJson(Map<String, dynamic> json) {
    final archId = (json['archetypeId'] ?? 'newcomer').toString();
    final archetype = ListeningArchetype.allArchetypes.firstWhere(
      (a) => a.id == archId,
      orElse: () => ListeningArchetype.allArchetypes.last,
    );
    return WrappedSummary(
      year: (json['year'] as num?)?.toInt() ?? DateTime.now().year,
      timeframeLabel: (json['timeframeLabel'] ?? '').toString(),
      totalMinutes: (json['totalMinutes'] as num?)?.toInt() ?? 0,
      totalHours: (json['totalHours'] as num?)?.toDouble() ?? 0.0,
      totalTracks: (json['totalTracks'] as num?)?.toInt() ?? 0,
      totalArtists: (json['totalArtists'] as num?)?.toInt() ?? 0,
      totalAlbums: (json['totalAlbums'] as num?)?.toInt() ?? 0,
      longestStreakDays: (json['longestStreakDays'] as num?)?.toInt() ?? 0,
      totalLanguages: (json['totalLanguages'] as num?)?.toInt() ?? 0,
      topTracks: (json['topTracks'] as List<dynamic>? ?? const [])
          .map((t) => WrappedTrackItem.fromJson(Map<String, dynamic>.from(t as Map)))
          .toList(),
      topArtist: json['topArtist'] is Map
          ? WrappedArtistItem.fromJson(
              Map<String, dynamic>.from(json['topArtist'] as Map))
          : null,
      topAlbum: json['topAlbum'] is Map
          ? WrappedAlbumItem.fromJson(
              Map<String, dynamic>.from(json['topAlbum'] as Map))
          : null,
      timelineMilestones:
          (json['timelineMilestones'] as List<dynamic>? ?? const [])
              .map((m) {
        final map = Map<String, dynamic>.from(m as Map);
        return WrappedTimelineMilestone(
          monthLabel: (map['monthLabel'] ?? '').toString(),
          title: (map['title'] ?? '').toString(),
          description: (map['description'] ?? '').toString(),
          imageUrl: map['imageUrl']?.toString(),
        );
      }).toList(),
      languages: (json['languages'] as List<dynamic>? ?? const []).map((l) {
        final map = Map<String, dynamic>.from(l as Map);
        return WrappedLanguageItem(
          name: (map['name'] ?? '').toString(),
          percentage: (map['percentage'] as num?)?.toInt() ?? 0,
          color: Color((map['color'] as num?)?.toInt() ?? 0xFF7D9D8B),
        );
      }).toList(),
      listeningContexts:
          (json['listeningContexts'] as List<dynamic>? ?? const []).map((c) {
        final map = Map<String, dynamic>.from(c as Map);
        final label = (map['label'] ?? '').toString();
        return WrappedContextItem(
          label: label,
          subLabel: (map['subLabel'] ?? '').toString(),
          percentage: (map['percentage'] as num?)?.toInt() ?? 0,
          icon: _contextIconForLabel(label),
        );
      }).toList(),
      archetype: archetype,
      peakHour: (json['peakHour'] as num?)?.toInt() ?? 0,
      peakHourLabel: (json['peakHourLabel'] ?? '').toString(),
      peakDayName: (json['peakDayName'] ?? '').toString(),
      topDay: json['topDay'] != null
          ? DateTime.tryParse(json['topDay'].toString())
          : null,
      topDayTrackCount: (json['topDayTrackCount'] as num?)?.toInt() ?? 0,
      isSampleData: json['isSampleData'] as bool? ?? false,
      hasSufficientHistory: json['hasSufficientHistory'] as bool? ?? false,
      isPreliminary: json['isPreliminary'] as bool? ?? false,
      isFinalized: json['isFinalized'] as bool? ?? false,
    );
  }

  static IconData _contextIconForLabel(String label) {
    final lower = label.toLowerCase();
    if (lower.contains('night')) return Icons.nightlight_round;
    if (lower.contains('morning')) return Icons.wb_sunny_rounded;
    if (lower.contains('afternoon')) return Icons.wb_twilight_rounded;
    return Icons.music_note_rounded;
  }
}

/// Shared annual calendar-year schedule for a Miee Wrapped edition (UTC).
class WrappedEditionSchedule {
  final int year;
  final DateTime periodStartUtc;
  final DateTime periodEndUtc;
  final DateTime aggregationAtUtc;
  final DateTime releaseAtUtc;
  final String status;

  const WrappedEditionSchedule({
    required this.year,
    required this.periodStartUtc,
    required this.periodEndUtc,
    required this.aggregationAtUtc,
    required this.releaseAtUtc,
    this.status = 'collecting',
  });

  /// Canonical shared calendar schedule for [year] in UTC:
  /// - Listening period: [Jan 1 00:00Z, Jan 1 (year+1) 00:00Z)
  /// - Aggregation prep: Dec 1 00:00Z (first week of December)
  /// - Public release: Dec 8 00:00Z (second week of December)
  factory WrappedEditionSchedule.forYear(
    int year, {
    DateTime? aggregationAtUtc,
    DateTime? releaseAtUtc,
    String? status,
  }) {
    final start = DateTime.utc(year, 1, 1);
    final end = DateTime.utc(year + 1, 1, 1);
    final agg = aggregationAtUtc?.toUtc() ?? DateTime.utc(year, 12, 1);
    final rel = releaseAtUtc?.toUtc() ?? DateTime.utc(year, 12, 8);
    return WrappedEditionSchedule(
      year: year,
      periodStartUtc: start,
      periodEndUtc: end,
      aggregationAtUtc: agg,
      releaseAtUtc: rel,
      status: status ?? 'collecting',
    );
  }

  bool isReleasedAt(DateTime nowUtc) =>
      status == 'released' || !nowUtc.toUtc().isBefore(releaseAtUtc);

  bool isAggregatingAt(DateTime nowUtc) =>
      !nowUtc.toUtc().isBefore(aggregationAtUtc) && !isReleasedAt(nowUtc);

  bool isFinalizedAt(DateTime nowUtc) =>
      !nowUtc.toUtc().isBefore(periodEndUtc);

  bool isPreliminaryAt(DateTime nowUtc) =>
      isReleasedAt(nowUtc) && nowUtc.toUtc().isBefore(periodEndUtc);
}

/// Shared annual eligibility state for Miee Wrapped.
///
/// Every user follows the exact same calendar-year schedule regardless of
/// account creation date. Account age or rolling 365-day windows are never used.
class WrappedEligibility {
  static const int firstEditionYear = 2026;

  final bool isEligible;
  final List<int> availableYears;
  final int activeYear;
  final WrappedEditionSchedule activeSchedule;
  final WrappedEditionSchedule upcomingSchedule;
  final int daysUntilRelease;
  final bool isPreliminary;
  final bool isFinalized;
  final String milestoneTitle;
  final String statusDescription;

  const WrappedEligibility({
    required this.isEligible,
    required this.availableYears,
    required this.activeYear,
    required this.activeSchedule,
    required this.upcomingSchedule,
    required this.daysUntilRelease,
    required this.isPreliminary,
    required this.isFinalized,
    required this.milestoneTitle,
    required this.statusDescription,
  });

  /// Computes shared annual Wrapped eligibility at [currentTime] (UTC).
  factory WrappedEligibility.compute({
    DateTime? currentTime,
    int? activeYearOverride,
    List<WrappedEditionSchedule>? editions,
    bool forceEligible = false,
  }) {
    final nowUtc = (currentTime ?? DateTime.now()).toUtc();
    final scheduleMap = <int, WrappedEditionSchedule>{};

    final maxYear = nowUtc.year < firstEditionYear ? firstEditionYear : nowUtc.year;
    for (int y = firstEditionYear; y <= maxYear; y++) {
      scheduleMap[y] = WrappedEditionSchedule.forYear(y);
    }
    if (editions != null) {
      for (final ed in editions) {
        scheduleMap[ed.year] = ed;
      }
    }

    final availableYears = scheduleMap.values
        .where((s) => s.isReleasedAt(nowUtc))
        .map((s) => s.year)
        .toList()
      ..sort();

    if (forceEligible && !availableYears.contains(maxYear)) {
      availableYears.add(maxYear);
      availableYears.sort();
    }

    final isEligible = forceEligible || availableYears.isNotEmpty;
    final activeYear =
        (activeYearOverride != null && availableYears.contains(activeYearOverride))
            ? activeYearOverride
            : (availableYears.isNotEmpty ? availableYears.last : maxYear);

    final activeSchedule =
        scheduleMap[activeYear] ?? WrappedEditionSchedule.forYear(activeYear);

    final currentYearSchedule =
        scheduleMap[maxYear] ?? WrappedEditionSchedule.forYear(maxYear);
    final upcomingSchedule = currentYearSchedule.isReleasedAt(nowUtc)
        ? WrappedEditionSchedule.forYear(maxYear + 1)
        : currentYearSchedule;

    final diffDays = upcomingSchedule.releaseAtUtc.difference(nowUtc).inDays;
    final daysUntilRelease = diffDays < 0 ? 0 : diffDays;

    final isPreliminary = activeSchedule.isPreliminaryAt(nowUtc);
    final isFinalized = activeSchedule.isFinalizedAt(nowUtc);

    final String milestoneTitle;
    final String statusDescription;
    if (isEligible) {
      milestoneTitle = 'Miee Wrapped $activeYear';
      statusDescription = isPreliminary
          ? 'Your $activeYear Wrapped is live (preliminary through Dec 31).'
          : 'Your $activeYear Wrapped edition is unlocked!';
    } else {
      milestoneTitle = 'Miee Wrapped ${upcomingSchedule.year} Coming Soon';
      statusDescription =
          'Unlocks in $daysUntilRelease days (second week of December).';
    }

    return WrappedEligibility(
      isEligible: isEligible,
      availableYears: availableYears,
      activeYear: activeYear,
      activeSchedule: activeSchedule,
      upcomingSchedule: upcomingSchedule,
      daysUntilRelease: daysUntilRelease,
      isPreliminary: isPreliminary,
      isFinalized: isFinalized,
      milestoneTitle: milestoneTitle,
      statusDescription: statusDescription,
    );
  }
}
