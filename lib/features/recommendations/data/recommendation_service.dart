import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/network/network_request_coordinator.dart';
import '../../../shared/models/music_item.dart';
import '../../../shared/models/track.dart';
import '../../history/data/supabase_listening_history_repository.dart';
import '../../history/domain/listening_history_repository.dart';
import '../../history/domain/listening_event.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import '../../onboarding/domain/artist_model.dart';
import '../../profile/domain/user_profile.dart';
import '../../youtube/domain/youtube_model.dart';
import '../../youtube/domain/music_result_classifier.dart';
import '../../youtube/domain/song_language_classifier.dart';
import '../../search/domain/search_deduplicator.dart';
import '../../search/domain/query_relevance_evaluator.dart';
import '../../youtube/data/youtube_repository.dart';
import '../../../core/audio/queue_diagnostics.dart';
import 'taste_profile_repository.dart';
import 'trending_music_service.dart';
import '../domain/candidate_ranker.dart';
import '../domain/discover_category.dart';
import '../domain/music_language_service.dart';
import '../domain/user_taste_profile.dart';

class _CachedDiscoverFeed {
  final DiscoverFeedPageResult result;
  final DateTime timestamp;
  const _CachedDiscoverFeed(this.result, this.timestamp);
  bool isExpired(Duration ttl) => DateTime.now().difference(timestamp) > ttl;
}

class RecommendationSections {
  final List<ArtistSummary> favoriteArtists;
  final List<MusicItem> fromYourArtists;
  final List<ArtistModel> relatedArtists;
  final List<MusicItem> popularTracks;
  final List<MusicItem> trendingTracks;
  final List<MusicItem> recentReleases;
  final List<MusicItem> discoverMore;
  final List<ListeningEvent> recentlyPlayed;
  final MusicItem? featuredTrack;

  const RecommendationSections({
    this.favoriteArtists = const [],
    this.fromYourArtists = const [],
    this.relatedArtists = const [],
    this.popularTracks = const [],
    this.trendingTracks = const [],
    this.recentReleases = const [],
    this.discoverMore = const [],
    this.recentlyPlayed = const [],
    this.featuredTrack,
  });
}

class RecommendationService {
  final YouTubeRepository _youtubeRepo;
  final ArtistRepository _artistRepo;
  final ListeningHistoryRepository _historyRepo;
  final TrendingMusicService _trendingService;
  final TasteProfileRepository? _tasteRepo;
  final CandidateRanker _candidateRanker;

  RecommendationService({
    YouTubeRepository? youtubeRepo,
    ArtistRepository? artistRepo,
    ListeningHistoryRepository? historyRepo,
    TrendingMusicService? trendingService,
    TasteProfileRepository? tasteRepo,
    CandidateRanker? candidateRanker,
  }) : _youtubeRepo = youtubeRepo ?? YouTubeRepository(),
       _artistRepo = artistRepo ?? DeezerArtistRepository(),
       _historyRepo = historyRepo ?? SupabaseListeningHistoryRepository(),
       _trendingService = trendingService ?? TrendingMusicService(),
       _tasteRepo = tasteRepo,
       _candidateRanker = candidateRanker ?? const CandidateRanker();

  /// Configurable exclusion window for recently recommended recordings so
  /// autoplay does not repeat the same songs across consecutive expansion
  /// rounds while never permanently excluding any track.
  static const Duration defaultRecentRecommendationWindow = Duration(hours: 2);
  static const int maxRecentRecommendedEntries = 120;

  /// Configurable exclusion window for recently played tracks from listening
  /// history.
  static const Duration defaultRecentPlaybackExclusionWindow = Duration(
    hours: 6,
  );

  final Map<String, DateTime> _recentlyRecommendedIds = {};
  final Map<String, DateTime> _recentlyRecommendedBaseKeys = {};

  /// Clears in-memory recently recommended tracking (useful for tests or
  /// explicit session resets).
  @visibleForTesting
  void clearRecentRecommendations() {
    _recentlyRecommendedIds.clear();
    _recentlyRecommendedBaseKeys.clear();
  }

  void _pruneExpiredRecentRecommendations(DateTime now, Duration window) {
    _recentlyRecommendedIds.removeWhere((_, ts) => now.difference(ts) > window);
    _recentlyRecommendedBaseKeys.removeWhere(
      (_, ts) => now.difference(ts) > window,
    );
    while (_recentlyRecommendedIds.length > maxRecentRecommendedEntries) {
      _recentlyRecommendedIds.remove(_recentlyRecommendedIds.keys.first);
    }
    while (_recentlyRecommendedBaseKeys.length > maxRecentRecommendedEntries) {
      _recentlyRecommendedBaseKeys.remove(
        _recentlyRecommendedBaseKeys.keys.first,
      );
    }
  }

  static String _normalizeTrackId(String id) {
    final trimmed = id.trim();
    if (trimmed.startsWith('youtube_')) {
      return trimmed.replaceFirst('youtube_', '');
    }
    return trimmed;
  }

  /// Extracts all normalized provider identifiers for [track], including both
  /// `track.id` and `track.sourceId` when present, so cross-provider
  /// duplicates (e.g. an iTunes/discovery Track linked to a YouTube video ID)
  /// are always recognized as the same recording.
  static Set<String> extractAllTrackIds(MusicItem track) {
    final ids = <String>{};
    final primary = _normalizeTrackId(track.id);
    if (primary.isNotEmpty) ids.add(primary);
    if (track is Track &&
        track.sourceId != null &&
        track.sourceId!.trim().isNotEmpty) {
      final src = _normalizeTrackId(track.sourceId!);
      if (src.isNotEmpty) ids.add(src);
    }
    return ids;
  }

  static String normalizeKey(String title, String artist) {
    var cleanT = title.toLowerCase().replaceAll(
      RegExp(r'[^\p{L}\p{N}]', unicode: true),
      '',
    );
    var cleanA = artist.toLowerCase().replaceAll(
      RegExp(r'[^\p{L}\p{N}]', unicode: true),
      '',
    );
    if (cleanT.isEmpty) cleanT = title.toLowerCase().trim();
    if (cleanA.isEmpty) cleanA = artist.toLowerCase().trim();
    return '$cleanT|$cleanA';
  }

  /// Checks whether [track] is legitimately attributed to [targetArtist], either as
  /// the primary artist, a collaborating co-artist, or verified composer/creator.
  ///
  /// Prevents unrelated tracks from appearing in artist-specific spotlights
  /// while preserving legitimate collaborations.
  static bool isTrackAttributedToArtist(MusicItem track, String targetArtist) {
    if (targetArtist.trim().isEmpty) return false;
    final cleanTarget = targetArtist.trim().toLowerCase();

    // 1. Direct or alias match
    final aliases = getArtistAliases(cleanTarget);

    // 2. Check track.artist tokens
    final trackArtist = track.artist.toLowerCase().trim();
    if (trackArtist.isNotEmpty) {
      if (aliases.any((alias) => trackArtist == alias)) return true;
      final creditedArtists = trackArtist
          .split(
            RegExp(
              r'\s*(&|,|\bfeat\.?|\bft\.?|\bwith\b|\band\b|\bx\b|\bvs\.?|\/)\s*',
              caseSensitive: false,
            ),
          )
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();

      for (final credited in creditedArtists) {
        if (aliases.any((alias) => isArtistNameMatch(credited, alias))) {
          return true;
        }
      }
    }

    // 3. Check raw artist/channel if available
    final rawArtist = (track is Track ? (track.rawArtist ?? '') : '')
        .toLowerCase()
        .trim();
    if (rawArtist.isNotEmpty) {
      if (aliases.any((alias) => isArtistNameMatch(rawArtist, alias))) {
        return true;
      }
    }

    // 4. Check raw title or title for structured credit clauses:
    // e.g. "Song | Movie | A.R. Rahman | Singer...", "Music: A. R. Rahman", "Composed by Anirudh"
    final rawTitle =
        (track is Track ? (track.rawTitle ?? track.title) : track.title)
            .toLowerCase();
    for (final alias in aliases) {
      if (_hasStructuredArtistCredit(rawTitle, alias)) {
        return true;
      }
    }

    return false;
  }

  /// Returns known aliases and spelling variations for [artistName].
  static List<String> getArtistAliases(String artistName) {
    final clean = artistName.trim().toLowerCase();
    final normalized = clean
        .replaceAll(RegExp(r'[\.\,\-]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final aliases = <String>{clean, normalized};

    // Specific well-known aliases and variations
    if (clean.contains('rahman') ||
        clean == 'a. r. rahman' ||
        clean == 'ar rahman') {
      aliases.addAll([
        'a. r. rahman',
        'a.r. rahman',
        'ar rahman',
        'a r rahman',
        'rahman',
        'arrahman',
        'a r rehman',
        'ar rehman',
      ]);
    } else if (clean.contains('anirudh')) {
      aliases.addAll(['anirudh ravichander', 'anirudh', 'anirudhravichander']);
    } else if (clean.contains('yuvan')) {
      aliases.addAll(['yuvan shankar raja', 'yuvan', 'ysr', 'yuvanshankar']);
    } else if (clean.contains('harris')) {
      aliases.addAll(['harris jayaraj', 'harris']);
    } else if (clean.contains('ilaiyaraaja') || clean.contains('ilayaraja')) {
      aliases.addAll(['ilaiyaraaja', 'ilaiyaraja', 'ilayaraja', 'raaja']);
    } else if (clean.contains('balasubrahmanyam') || clean == 'spb') {
      aliases.addAll([
        's. p. balasubrahmanyam',
        'sp balasubrahmanyam',
        'spb',
        's p balasubrahmanyam',
        'balasubrahmanyam',
      ]);
    } else if (clean.contains('chithra')) {
      aliases.addAll(['k. s. chithra', 'ks chithra', 'chithra']);
    } else if (clean.contains('arijit')) {
      aliases.addAll(['arijit singh', 'arijit']);
    } else if (clean.contains('shreya')) {
      aliases.addAll(['shreya ghoshal', 'shreya']);
    } else if (clean.contains('sid sriram')) {
      aliases.addAll(['sid sriram']);
    } else if (clean.contains('santhosh narayanan')) {
      aliases.addAll(['santhosh narayanan', 'sana']);
    } else if (clean.contains('sai abhyankkar')) {
      aliases.addAll(['sai abhyankkar', 'sai abhyankar']);
    } else if (clean.contains('jonita')) {
      aliases.addAll(['jonita gandhi', 'jonita']);
    }

    return aliases.toList();
  }

  static bool isArtistNameMatch(String credited, String alias) {
    final cleanCredited = credited.trim().toLowerCase();
    final cleanAlias = alias.trim().toLowerCase();
    if (cleanCredited == cleanAlias) return true;

    final normCredited = cleanCredited
        .replaceAll(RegExp(r'[\.\,\-]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final normAlias = cleanAlias
        .replaceAll(RegExp(r'[\.\,\-]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normCredited == normAlias) return true;

    if (cleanAlias.length >= 4) {
      final pattern = RegExp(r'\b' + RegExp.escape(cleanAlias) + r'\b');
      if (pattern.hasMatch(cleanCredited)) return true;
    }

    return false;
  }

  static bool _hasStructuredArtistCredit(String title, String alias) {
    if (alias.length < 3) return false;
    final lowerTitle = title.toLowerCase();

    final prefixes = [
      'music:',
      'music by',
      'composed by',
      'composer:',
      'singer:',
      'singers:',
      'ft.',
      'feat.',
      'featuring',
    ];
    for (final prefix in prefixes) {
      final idx = lowerTitle.indexOf(prefix);
      if (idx != -1) {
        final after = lowerTitle.substring(idx + prefix.length).trim();
        if (after.startsWith(alias) ||
            isArtistNameMatch(
              after.split(RegExp(r'[\|\,\-\•]')).first.trim(),
              alias,
            )) {
          return true;
        }
      }
    }

    final clauses = lowerTitle.split(RegExp(r'\s*(\||•|\/\/)\s*'));
    for (final clause in clauses) {
      final cleanClause = clause.trim();
      if (isArtistNameMatch(cleanClause, alias)) {
        return true;
      }
    }

    final dashes = lowerTitle.split(RegExp(r'\s*[\-\–\—]\s*'));
    if (dashes.length >= 2) {
      for (final part in dashes) {
        if (isArtistNameMatch(part.trim(), alias)) {
          return true;
        }
      }
    }

    return false;
  }

  /// Filters out playlists, multi-song compilations, jukeboxes, full movies, podcasts, and comedy sketches
  /// while strictly preserving genuine individual songs.
  static bool isLegitimateSong(YouTubeVideo video) {
    if (!MusicResultClassifier.isValidIndividualSong(video)) {
      return false;
    }
    final raw = video.rawTitle ?? video.title;
    final title = raw.toLowerCase();
    final durationSec = _parseDurationSeconds(video.duration);

    // 1. Spoken-word, interview, podcast, behind-the-scenes, editorial storytelling
    final editorialClipRegex = RegExp(
      r'\b(shares\s+the|shares\s+his|shares\s+her|talks\s+about|speaks\s+about|'
      r'opens\s+up|reveals\b.*\bstory|story\s+behind|creator\s+commentary|'
      r'artist\s+discussion|sneak\s+peek|special\s+glimpse|first\s+glimpse)\b',
      caseSensitive: false,
    );
    if (title.contains('podcast') ||
        title.contains('episode #') ||
        title.contains('interview with') ||
        title.contains('exclusive interview') ||
        title.contains('press meet') ||
        title.contains('trailer') ||
        title.contains('teaser') ||
        title.contains('audio launch') ||
        title.contains('making of') ||
        title.contains('behind the scenes') ||
        title.contains('audio commentary') ||
        editorialClipRegex.hasMatch(raw) ||
        RegExp(r'\bep\.?\s*\d+\b', caseSensitive: false).hasMatch(title)) {
      return false;
    }

    // 2. Full movie / comedy scenes / movie scene compilations
    if (title.contains('full movie') ||
        title.contains('tamil movie') ||
        title.contains('telugu movie') ||
        title.contains('hindi movie') ||
        title.contains('malayalam movie') ||
        title.contains('kannada movie') ||
        title.contains('comedy scene') ||
        title.contains('best scenes') ||
        title.contains('movie scenes') ||
        title.contains('scene collection')) {
      return false;
    }

    // 3. Jukeboxes, continuous mixes, back to back, and expanded compilation/mix patterns
    if (MusicResultClassifier.isCompilationOrMixTitle(raw) ||
        title.contains('jukebox') ||
        title.contains('continuous mix') ||
        title.contains('non stop') ||
        title.contains('nonstop') ||
        title.contains('mashup mix') ||
        title.contains('mega mix') ||
        title.contains('megamix') ||
        title.contains('audio jukebox') ||
        title.contains('video jukebox') ||
        title.contains('all songs jukebox') ||
        title.contains('back to back') ||
        title.contains('b2b songs') ||
        title.contains('songs jukebox')) {
      return false;
    }

    // 4. Multi-song collections: "Top 10", "Top 20", "Top 50", "Best of", "All Songs", etc.
    final compilationRegex = RegExp(
      r'(\btop\s*\d+\b|\bbest\s+of\b|\bhit\s+songs\s+collection\b|\ball\s+songs\b|\bfull\s+album\b|\bfull\s+playlist\b|\bplaylist\b|\bcompilation\b|\bsongs\s+collection\b)',
      caseSensitive: false,
    );
    if (compilationRegex.hasMatch(title)) {
      return false;
    }

    // 4b. Milestone views / promotional celebration teasers
    final milestonePromoRegex = RegExp(
      r'(\b\d+\s*[mbk]\+?\s*views\b|\bcelebration\s*video\b|\bsuccess\s*meet\b|\bthanks\s*meet\b)',
      caseSensitive: false,
    );
    if (milestonePromoRegex.hasMatch(raw)) {
      return false;
    }

    // 4c. Implausibly short clips (< 20s) and ambiguous short clips (< 65s) without explicit music evidence
    final isShortForm =
        title.contains('intro') ||
        title.contains('interlude') ||
        title.contains('skit') ||
        title.contains('prelude') ||
        title.contains('outro') ||
        title.contains('theme');
    if (durationSec > 0 && durationSec < 20 && !isShortForm) {
      return false;
    }
    if (durationSec > 0 && durationSec < 65) {
      final channelLower = (video.rawChannelTitle ?? video.channelTitle)
          .toLowerCase();
      final hasMusicalEvidence =
          isShortForm ||
          channelLower.endsWith('- topic') ||
          title.contains('song') ||
          title.contains('audio') ||
          title.contains('lyrical') ||
          title.contains('ost') ||
          title.contains('bgm') ||
          title.contains('acoustic') ||
          title.contains('live') ||
          title.contains('remix') ||
          title.contains('instrumental');
      if (!hasMusicalEvidence) {
        return false;
      }
    }

    // 5. Long-form video heuristics: require legitimate musical genre indicators
    if (durationSec >= 480) {
      final isLegitimateLongMusic =
          title.contains('raga') ||
          title.contains('alapana') ||
          title.contains('symphony') ||
          title.contains('carnatic') ||
          title.contains('kriti') ||
          title.contains('varnam') ||
          title.contains('soundtrack') ||
          title.contains('ost') ||
          title.contains('concert') ||
          title.contains('live at') ||
          title.contains('live in') ||
          title.contains('orchestra') ||
          title.contains('extended mix') ||
          title.contains('dj mix');
      if (!isLegitimateLongMusic) {
        return false;
      }
    }

    if (durationSec > 2100) {
      return false;
    }

    return true;
  }

  static int _parseDurationSeconds(String durationStr) {
    if (durationStr.isEmpty) return 0;
    final parts = durationStr.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      return m * 60 + s;
    } else if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = int.tryParse(parts[2]) ?? 0;
      return h * 3600 + m * 60 + s;
    }
    return 0;
  }

  static int rankDiscoverCandidate(YouTubeVideo video) {
    int score = 100;
    final raw = (video.rawTitle ?? video.title).toLowerCase();
    final ch = (video.rawChannelTitle ?? video.channelTitle).toLowerCase();

    if (ch.contains('topic')) score += 30;
    if (ch.contains('vevo') || ch.contains('official')) score += 20;

    if (raw.contains('official audio') ||
        raw.contains('official video') ||
        raw.contains('lyric video')) {
      score += 15;
    }

    if (raw.contains('hits')) score -= 10;
    if (raw.contains('remix')) score -= 15;

    return score;
  }

  /// Fetches up to [limit] individual legitimate tracks for a specific [artist],
  /// prioritizing songs in [preferredLanguages] if specified, with support for progressive [page] pagination.
  Future<List<MusicItem>> getTracksForArtist(
    ArtistSummary artist, {
    int limit = 15,
    int page = 1,
    List<String> preferredLanguages = const [],
  }) async {
    final tracks = <MusicItem>[];
    try {
      final rawVideos = await _youtubeRepo.getArtistTracks(
        artist.name,
        page: page,
        limit: limit,
        preferredLanguages: preferredLanguages,
        priority: NetworkPriority.backgroundDiscovery,
      );

      final seenIds = <String>{};
      final candidateTracks = <MusicItem>[];

      for (final v in rawVideos) {
        if (!isLegitimateSong(v)) continue;
        final track = v.toTrack(reliableArtist: artist.name);
        if (!isTrackAttributedToArtist(track, artist.name)) {
          debugPrint(
            '[RecommendationService] Track "${track.title}" by "${track.artist}" excluded: not attributed to "${artist.name}"',
          );
          continue;
        }
        if (seenIds.add(track.id)) {
          candidateTracks.add(track);
        }
      }

      // Rank candidates according to user's preferred languages
      return MusicLanguageService.rankAndDeduplicate(
        candidateTracks,
        preferredLanguages,
        limit: limit,
      );
    } catch (e) {
      debugPrint(
        '[RecommendationService] Fetch error for ${artist.name} (page $page): $e',
      );
    }
    return tracks;
  }

  /// Loads personalized sections tailored to [profile] backed by genuine
  /// provider charts, multi-artist rotation, new artist discovery, and deterministic ranking.
  Future<RecommendationSections> getPersonalizedSections({
    required UserProfile? profile,
  }) async {
    final rawSelected = profile?.selectedArtists ?? [];
    final hasUserSelected = rawSelected.isNotEmpty;

    final effectiveArtists = hasUserSelected
        ? rawSelected
        : DeezerArtistRepository.staticCuratedArtists
              .take(8)
              .map((a) => a.toSummary())
              .toList();

    final uid = profile?.uid;
    final history = await _historyRepo.getRecentHistory(uid: uid, limit: 30);
    final tasteProfile = (uid != null && uid.isNotEmpty && _tasteRepo != null)
        ? await _tasteRepo!.getProfile(uid)
        : UserTasteProfile.empty(uid ?? '');

    final preferredLanguages = MusicLanguageService.getPreferredLanguages(
      history: history,
      profile: profile,
    );
    final historyKeys = history
        .map((e) => normalizeKey(e.title, e.artist))
        .toSet();

    final seenTrackKeys = <String>{...historyKeys};
    final seenTrackIds = <String>{};

    // ── 1. Trending & Popular Releases (Genuine Provider Chart Data) ──────────
    List<Track> trendingTracks = [];
    List<Track> recentReleases = [];

    try {
      final chartResult = await _trendingService.getTrendingAndRecentReleases();
      trendingTracks = chartResult.trendingTracks;
      recentReleases = await _verifyAndResolveRecentReleases(
        chartResult.recentReleases,
      );
    } catch (e) {
      debugPrint('[RecommendationService] Trending fetch error: $e');
    }

    // ── 2. From Your Artists (Multi-Artist Rotation & Depth - Parallel) ──────
    final fromYourArtists = <MusicItem>[];
    // Deduplicate selectedArtists by normalized name within one recommendation session
    final seenSelectedNames = <String>{};
    final selectedArtistsToQuery = <ArtistSummary>[];
    for (final artist in effectiveArtists) {
      final normName = artist.name.trim().toLowerCase();
      if (normName.isEmpty || !seenSelectedNames.add(normName)) continue;
      selectedArtistsToQuery.add(artist);
      if (selectedArtistsToQuery.length >= 4) break;
    }

    // Fetch tracks for each selected artist concurrently to avoid slow sequential waterfalls
    final artistTrackBatches = <String, List<MusicItem>>{};
    try {
      final futures = selectedArtistsToQuery.map((artist) async {
        try {
          final tracks = await getTracksForArtist(
            artist,
            limit: 4,
            preferredLanguages: preferredLanguages,
          ).timeout(const Duration(seconds: 4), onTimeout: () => <MusicItem>[]);
          return MapEntry(artist.name, tracks);
        } catch (_) {
          return MapEntry(artist.name, <MusicItem>[]);
        }
      });
      final results = await Future.wait(futures);
      for (final entry in results) {
        if (entry.value.isNotEmpty) {
          artistTrackBatches[entry.key] = entry.value;
        }
      }
    } catch (e) {
      debugPrint(
        '[RecommendationService] Artist tracks concurrent fetch error: $e',
      );
    }

    // Populate fromYourArtists strictly with the verified tracks for the initial spotlighted artist
    if (effectiveArtists.isNotEmpty) {
      final initialArtist = effectiveArtists.first;
      final initialBatch = artistTrackBatches[initialArtist.name] ?? const [];
      for (final t in initialBatch) {
        final key = normalizeKey(t.title, t.artist);
        if (seenTrackIds.add(t.id) && !seenTrackKeys.contains(key)) {
          fromYourArtists.add(t);
          seenTrackKeys.add(key);
        }
      }
    }

    // ── 3. Discover New Artists (Outside User's Selected Artists - Parallel) ────
    final relatedArtists = <ArtistModel>[];
    final selectedIds = effectiveArtists.map((a) => a.id).toSet();
    final selectedNames = effectiveArtists
        .map((a) => a.name.toLowerCase().trim())
        .toSet();

    if (hasUserSelected) {
      try {
        final relatedFutures = rawSelected.take(3).map((artist) async {
          try {
            return await _artistRepo
                .getRelatedArtists(artist.id)
                .timeout(
                  const Duration(seconds: 3),
                  onTimeout: () => <ArtistModel>[],
                );
          } catch (_) {
            return <ArtistModel>[];
          }
        });
        final allRelated = await Future.wait(relatedFutures);
        for (final relatedList in allRelated) {
          for (final r in relatedList) {
            final rNameClean = r.name.toLowerCase().trim();
            if (!selectedIds.contains(r.id) &&
                !selectedNames.contains(rNameClean) &&
                !relatedArtists.any(
                  (a) =>
                      a.id == r.id || a.name.toLowerCase().trim() == rNameClean,
                )) {
              relatedArtists.add(r);
              if (relatedArtists.length >= 8) break;
            }
          }
          if (relatedArtists.length >= 8) break;
        }
      } catch (e) {
        debugPrint(
          '[RecommendationService] Related concurrent fetch error: $e',
        );
      }
    }

    // If still need more to explore, derive artists from live trending/recent releases
    // before falling back to curated artists
    if (relatedArtists.length < 8) {
      for (final t in [...trendingTracks, ...recentReleases]) {
        final name = t.artist.trim();
        final lower = name.toLowerCase();
        if (name.isEmpty ||
            lower == 'unknown artist' ||
            selectedNames.contains(lower) ||
            relatedArtists.any((r) => r.name.toLowerCase().trim() == lower)) {
          continue;
        }
        relatedArtists.add(
          ArtistModel(
            id: 'trend_${lower.hashCode}',
            name: name,
            imageUrl: t.imageUrl,
          ),
        );
        if (relatedArtists.length >= 8) break;
      }
    }

    if (relatedArtists.length < 8) {
      final curated = DeezerArtistRepository.staticCuratedArtists
          .where(
            (a) =>
                !selectedIds.contains(a.id) &&
                !selectedNames.contains(a.name.toLowerCase().trim()) &&
                !relatedArtists.any((r) => r.id == a.id),
          )
          .take(8 - relatedArtists.length)
          .toList();
      relatedArtists.addAll(curated);
    }

    // ── 4. Discover More (Personalized, Diverse & Ranked) ─────────────────────
    final discoverMore = <MusicItem>[];
    const targetDiscoverCount = 18;

    // REC-01 FIX: Capture exclusions from prior shelves BEFORE collecting discoverMore candidates.
    // Candidates intended for discoverMore must not exclude themselves from ranking.
    final priorShelfTrackIds = Set<String>.from(seenTrackIds);
    final priorShelfTrackKeys = Set<String>.from(seenTrackKeys);

    // Helper to evaluate and add candidates with deterministic quality & language-certainty filtering
    final preferredLangSet = preferredLanguages
        .map((l) => l.toLowerCase().trim())
        .where((l) => l.isNotEmpty)
        .toSet();
    void addCandidate(MusicItem track) {
      if (discoverMore.length >= targetDiscoverCount) return;
      if (preferredLangSet.isNotEmpty) {
        final cls = SongLanguageClassifier.classifyTextDetailed(
          title: track.title,
          artistHint: track.artist,
        );
        if (cls.hasSupporting &&
            cls.language != null &&
            !preferredLangSet.contains(cls.language!.toLowerCase().trim())) {
          return;
        }
      }
      final key = normalizeKey(track.title, track.artist);
      if (seenTrackIds.add(track.id) && seenTrackKeys.add(key)) {
        discoverMore.add(track);
      }
    }

    // Source 0: Artist-independent language-first discovery across the whole catalogue
    if (preferredLanguages.isNotEmpty) {
      final primaryLang = preferredLanguages.first.trim();
      if (primaryLang.isNotEmpty) {
        final langQueries = [
          '$primaryLang new releases songs',
          '$primaryLang indie independent songs',
          '$primaryLang movie songs',
          '$primaryLang unplugged acoustic songs',
        ];
        try {
          final langBatches = await Future.wait(
            langQueries.map(
              (q) => _youtubeRepo
                  .search(q, priority: NetworkPriority.backgroundDiscovery)
                  .timeout(
                    const Duration(seconds: 4),
                    onTimeout: () => <YouTubeVideo>[],
                  ),
            ),
          );
          final langCandidates =
              langBatches.expand((b) => b).where(isLegitimateSong).toList()
                ..sort(
                  (a, b) =>
                      rankDiscoverCandidate(b)
                          .compareTo(rankDiscoverCandidate(a)),
                );
          for (final v in langCandidates.take(8)) {
            addCandidate(v.toTrack());
          }
        } catch (e) {
          debugPrint(
            '[RecommendationService] Language-first discovery error for $primaryLang: $e',
          );
        }
      }
    }

    // Source A: Playable tracks from discovered/related artists
    for (final rel in relatedArtists.take(4)) {
      if (discoverMore.length >= targetDiscoverCount) break;
      try {
        final rawRelVideos = <YouTubeVideo>[];
        final topLang = preferredLanguages.isNotEmpty
            ? preferredLanguages.first
            : null;
        if (topLang != null && topLang.trim().isNotEmpty) {
          final langVideos = await _youtubeRepo.search(
            '${rel.name} $topLang song',
          );
          rawRelVideos.addAll(langVideos);
        }
        final generalVideos = await _youtubeRepo.search('${rel.name} song');
        rawRelVideos.addAll(generalVideos);

        final valid = rawRelVideos.where(isLegitimateSong).toList();
        valid.sort(
          (a, b) =>
              rankDiscoverCandidate(b).compareTo(rankDiscoverCandidate(a)),
        );
        for (final v in valid.take(2)) {
          addCandidate(v.toTrack(reliableArtist: rel.name));
        }
      } catch (e) {
        debugPrint(
          '[RecommendationService] Discover related candidate error for ${rel.name}: $e',
        );
      }
    }

    // Source B: Provider-backed trending tracks (ranked after top tier)
    for (final chartTrack in trendingTracks.skip(6)) {
      if (discoverMore.length >= targetDiscoverCount) break;
      addCandidate(chartTrack);
    }

    // Source C: Verified recent releases
    for (final releaseTrack in recentReleases) {
      if (discoverMore.length >= targetDiscoverCount) break;
      addCandidate(releaseTrack);
    }

    // Build chart rank map for deterministic scoring
    final chartRanks = <String, int>{};
    for (int i = 0; i < trendingTracks.length; i++) {
      final rank = i + 1;
      final t = trendingTracks[i];
      final cleanId = _normalizeTrackId(t.id);
      chartRanks[cleanId] = rank;
      chartRanks[t.id] = rank;
      chartRanks['${t.title.toLowerCase().trim()}|${t.artist.toLowerCase().trim()}'] =
          rank;
    }

    // ── 5. Popular Tracks (Backwards Compatibility & Chart Depth) ────────────
    // If trendingTracks from provider has items, use them; otherwise fallback to search
    final popularTracks = trendingTracks.isNotEmpty
        ? trendingTracks
        : fromYourArtists.take(8).toList();

    // ── 6. Featured Track for Hero Banner ───────────────────────────────────
    final featuredTrack =
        trendingTracks.firstOrNull ??
        fromYourArtists.firstOrNull ??
        discoverMore.firstOrNull;

    final rankedDiscoverMore = _candidateRanker.rankCandidates(
      candidates: discoverMore,
      tasteProfile: tasteProfile,
      preferredLanguages: preferredLanguages,
      chartRanks: chartRanks,
      recentHistory: history,
      limit: targetDiscoverCount,
      excludedTrackIds: priorShelfTrackIds,
      excludedRecordingKeys: priorShelfTrackKeys,
    );

    // Fall back gracefully to original candidates if filtered set is empty
    final finalDiscoverMore = rankedDiscoverMore.isNotEmpty
        ? rankedDiscoverMore
        : MusicLanguageService.rankAndDeduplicate(
            discoverMore,
            preferredLanguages,
            limit: targetDiscoverCount,
          );

    final sections = RecommendationSections(
      favoriteArtists: effectiveArtists,
      fromYourArtists: fromYourArtists,
      relatedArtists: relatedArtists.take(8).toList(),
      popularTracks: popularTracks,
      trendingTracks: trendingTracks,
      recentReleases: recentReleases,
      discoverMore: finalDiscoverMore,
      recentlyPlayed: history,
      featuredTrack: featuredTrack,
    );
    _cachedSections = sections;
    return sections;
  }

  RecommendationSections? _cachedSections;
  RecommendationSections? get cachedSections => _cachedSections;

  /// Verifies candidate recent releases, ensuring each item corresponds to a verified,
  /// playable YouTube music track before presenting it in the Recent Releases section.
  /// Candidates that cannot be verified are excluded.
  Future<List<Track>> _verifyAndResolveRecentReleases(
    List<Track> rawReleases,
  ) async {
    if (rawReleases.isEmpty) return const [];
    final verified = <Track>[];
    for (final track in rawReleases) {
      if (verified.length >= 8) break;
      final rawT = track.rawTitle ?? track.title;
      final rawA = track.rawArtist ?? track.artist;

      final cleanId = track.id.replaceFirst('youtube_', '');
      if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(cleanId)) {
        final candidate = YouTubeVideo(
          id: cleanId,
          title: track.title,
          channelTitle: track.artist,
          thumbnailUrl: track.imageUrl,
          duration: track.duration,
          viewCount: '',
          rawTitle: rawT,
          rawChannelTitle: rawA,
        );
        if (MusicResultClassifier.isValidIndividualSong(candidate)) {
          verified.add(track);
        }
        continue;
      }

      // Defer YouTube video-ID resolution until playback is actually requested
      // for chart/metadata tracks (wm_chart_..., itunes_...) that already have
      // verified title and artist metadata. This eliminates the Home startup search storm.
      if (track.title.trim().isNotEmpty && track.artist.trim().isNotEmpty) {
        verified.add(track);
      }
    }
    return verified;
  }

  /// Generates dynamic upcoming queue recommendations when the playback queue
  /// Evaluates and generates truly related upcoming track recommendations for the playing queue.
  ///
  /// Strict Rules:
  /// - Prioritizes the same artist, same album, or verified musical relationships.
  /// - Excludes derivative edits (karaoke, covers, fan edits, compilation mixes, live recordings).
  /// - Strictly NEVER falls back to unrelated regional trending songs or arbitrary curated artists.
  /// - If no reliable recommendation is available, returns an empty list leaving the queue untouched.
  int _autoplayExpansionRound = 0;

  static const Map<String, List<String>> _relatedGenreMap = {
    'film score': ['melody', 'romantic', 'indie', 'acoustic'],
    'melody': ['indie', 'romantic', 'acoustic', 'pop'],
    'indie': ['melody', 'acoustic', 'pop', 'folk'],
    'romantic': ['melody', 'acoustic', 'indie', 'pop'],
    'pop': ['indie', 'hip-hop', 'melody', 'electronic'],
    'hip-hop': ['rap', 'pop', 'electronic', 'indie'],
    'rap': ['hip-hop', 'pop', 'electronic'],
    'rock': ['indie', 'alternative', 'acoustic', 'pop'],
    'acoustic': ['indie', 'melody', 'folk', 'romantic'],
    'folk': ['acoustic', 'indie', 'melody'],
    'kuthu': ['mass', 'dance', 'pop', 'hip-hop'],
    'mass': ['kuthu', 'dance', 'hip-hop', 'film score'],
    'electronic': ['pop', 'hip-hop', 'indie'],
  };

  /// Returns related genres for controlled genre diversity without inventing
  /// an unrelated genre when [genre] is empty/unknown.
  @visibleForTesting
  static List<String> relatedGenresFor(String genre) {
    final norm = genre.trim().toLowerCase();
    if (norm.isEmpty) return const [];
    final direct = _relatedGenreMap[norm];
    if (direct != null) return direct;
    for (final entry in _relatedGenreMap.entries) {
      if (norm.contains(entry.key) || entry.key.contains(norm)) {
        return entry.value;
      }
    }
    return const [];
  }

  /// Configurable scoring weights for language-aware autoplay queue generation.
  ///
  /// Design rationale:
  /// - [verifiedMatchKnownBonus] (+60) and [verifiedMatchSupportingBonus] (+45)
  ///   ensure verified seed-language matches consistently outrank untagged
  ///   candidates from any single discovery strategy (e.g. `related_tracks` at
  ///   100 vs `language_discovery` at 54 + 60 = 114).
  /// - [unknownLanguagePenalty] (-25) and [ambiguousLanguagePenalty] (-35)
  ///   conservatively demote untagged or conflicting-tag tracks without
  ///   conflating unknown with match.
  /// - [mismatchPenalty] (-140) guarantees popularity or artist similarity can
  ///   never override a confirmed language mismatch.
  static const double verifiedMatchKnownBonus = 60.0;
  static const double verifiedMatchSupportingBonus = 45.0;
  static const double unknownLanguagePenalty = -25.0;
  static const double ambiguousLanguagePenalty = -35.0;
  static const double mismatchPenalty = -140.0;
  static const double userDistributionBonusScale = 20.0;

  /// Selects up to [limit] tracks deterministically from [pool] using:
  /// - hard `maxTracksPerArtist = 2` cap,
  /// - optional `maxUnknownTracks` cap to prevent untagged cross-language tracks
  ///   from flooding a confidently language-matched queue,
  /// - soft spacing penalties for consecutive same artist / album / genre.
  @visibleForTesting
  static List<MusicItem> selectDiverseUpcoming({
    required List<
      ({
        MusicItem track,
        double score,
        String artistNorm,
        String albumNorm,
        String genreNorm,
        String strategy,
      })
    >
    pool,
    required int limit,
    int maxTracksPerArtist = 2,
    int? maxUnknownTracks,
    Map<String, LanguageCompatibility>? compatibilityByTrackId,
    Map<String, int>? initialArtistCounts,
    String? seedArtistNorm,
    String? seedAlbumNorm,
    String? seedGenreNorm,
  }) {
    if (pool.isEmpty || limit <= 0) return const [];

    final remaining = List.of(pool)..sort((a, b) => b.score.compareTo(a.score));
    final selected = <MusicItem>[];
    final artistCounts = <String, int>{...?initialArtistCounts};
    int unknownSelected = 0;
    String lastArtist = (seedArtistNorm ?? '').trim();
    String lastAlbum = (seedAlbumNorm ?? '').trim();
    String lastGenre = (seedGenreNorm ?? '').trim();

    while (selected.length < limit && remaining.isNotEmpty) {
      int bestIdx = -1;
      double bestEffectiveScore = double.negativeInfinity;

      for (int i = 0; i < remaining.length; i++) {
        final cand = remaining[i];
        final aCount = artistCounts[cand.artistNorm] ?? 0;
        if (cand.artistNorm.isNotEmpty && aCount >= maxTracksPerArtist) {
          continue;
        }
        if (maxUnknownTracks != null && compatibilityByTrackId != null) {
          final compat = compatibilityByTrackId[cand.track.id];
          if ((compat == LanguageCompatibility.unknown ||
                  compat == LanguageCompatibility.ambiguous) &&
              unknownSelected >= maxUnknownTracks) {
            continue;
          }
        }

        double effective = cand.score;
        // Encourage artist, album, and genre variety without overriding hard filters.
        if (cand.artistNorm.isNotEmpty && cand.artistNorm == lastArtist) {
          effective -= 30.0;
        } else if (aCount > 0) {
          effective -= 10.0 * aCount;
        }
        if (cand.albumNorm.isNotEmpty && cand.albumNorm == lastAlbum) {
          effective -= 18.0;
        }
        if (cand.genreNorm.isNotEmpty && cand.genreNorm == lastGenre) {
          effective -= 12.0;
        }

        if (effective > bestEffectiveScore) {
          bestEffectiveScore = effective;
          bestIdx = i;
        }
      }

      if (bestIdx < 0) break;
      final picked = remaining.removeAt(bestIdx);
      selected.add(picked.track);
      if (compatibilityByTrackId != null) {
        final compat = compatibilityByTrackId[picked.track.id];
        if (compat == LanguageCompatibility.unknown ||
            compat == LanguageCompatibility.ambiguous) {
          unknownSelected++;
        }
      }
      if (picked.artistNorm.isNotEmpty) {
        artistCounts[picked.artistNorm] =
            (artistCounts[picked.artistNorm] ?? 0) + 1;
      }
      lastArtist = picked.artistNorm;
      lastAlbum = picked.albumNorm;
      lastGenre = picked.genreNorm;
    }

    return selected;
  }

  Future<List<MusicItem>> getUpcomingQueueRecommendations({
    required MusicItem currentTrack,
    required List<MusicItem> currentQueue,
    UserProfile? profile,
    int limit = 10,
    Duration recentRecommendationWindow = defaultRecentRecommendationWindow,
    Duration recentPlaybackExclusionWindow =
        defaultRecentPlaybackExclusionWindow,
    DateTime? now,
  }) async {
    final referenceTime = now ?? DateTime.now();
    _pruneExpiredRecentRecommendations(
      referenceTime,
      recentRecommendationWindow,
    );

    final expansionRound = _autoplayExpansionRound++;
    final rejectionCounts = <String, int>{};
    int rawCandidatesCount = 0;
    int duplicatesRemoved = 0;
    int queueExclusions = 0;
    int recentHistoryExclusions = 0;
    void recordRejection(String reason) {
      rejectionCounts[reason] = (rejectionCounts[reason] ?? 0) + 1;
    }

    final queueKeys = currentQueue
        .map((t) => SearchDeduplicator.computeRecordingKey(t))
        .toSet();
    final queueBaseKeys = currentQueue
        .map((t) => SearchDeduplicator.computeLanguageAgnosticRecordingKey(t))
        .toSet();
    final queueIds = <String>{
      for (final t in currentQueue) ...extractAllTrackIds(t),
    };

    // Include currentTrack keys and all provider IDs to prevent immediate duplicate
    queueKeys.add(SearchDeduplicator.computeRecordingKey(currentTrack));
    queueBaseKeys.add(
      SearchDeduplicator.computeLanguageAgnosticRecordingKey(currentTrack),
    );
    queueIds.addAll(extractAllTrackIds(currentTrack));

    final currentRawTitle =
        (currentTrack is Track && currentTrack.rawTitle != null)
        ? currentTrack.rawTitle!
        : currentTrack.title;
    final seedLangClass = SongLanguageClassifier.classifyItemDetailed(
      currentTrack,
    );
    final seedLanguage =
        seedLangClass.hasSupporting && seedLangClass.language != null
        ? seedLangClass.language!
        : 'Unknown';
    final seedIsDevotional = MusicResultClassifier.isDevotionalContent(
      title: currentRawTitle,
      channel: currentTrack.artist,
    );

    bool isValidAutoplayVideo(YouTubeVideo v) {
      if (!isLegitimateSong(v)) {
        recordRejection('not_legitimate_song');
        return false;
      }
      final reason = MusicResultClassifier.autoplayRejectionReason(
        v,
        seedIsDevotional: seedIsDevotional,
      );
      if (reason != null) {
        recordRejection(reason);
        return false;
      }
      return true;
    }

    final currentArtist = currentTrack.artist.trim();
    final creditedArtists = _extractIndividualArtists(currentArtist);
    final primaryArtistQuery = creditedArtists.firstOrNull ?? currentArtist;
    final currentArtistNorm = SearchDeduplicator.normalizeArtist(
      primaryArtistQuery,
    );
    final seedAlbumNorm =
        (currentTrack is Track && currentTrack.albumName != null)
        ? currentTrack.albumName!.trim().toLowerCase()
        : '';
    const seedGenreRaw = '';
    const seedGenreNorm = '';
    const activeGenre = '';

    final currentBaseTitle = SearchDeduplicator.queueSongTitleKey(currentTrack);

    final configuredLanguages = profile?.preferredLanguages ?? const <String>[];
    List<String> preferredLanguages = configuredLanguages;
    Map<String, double> userLangDistribution = const {};
    String langContextSource = configuredLanguages.isNotEmpty
        ? 'explicit_user_preference'
        : (seedLanguage != 'Unknown' ? 'verified_seed_language' : 'unknown');

    final uid = profile?.uid;
    if (uid != null && uid.trim().isNotEmpty) {
      try {
        final history = await _historyRepo
            .getRecentHistory(uid: uid, limit: 40)
            .timeout(const Duration(seconds: 2), onTimeout: () => const []);
        userLangDistribution = MusicLanguageService.getLanguageDistribution(
          history: history,
        );
        if (preferredLanguages.isEmpty && seedLanguage == 'Unknown') {
          preferredLanguages = MusicLanguageService.getPreferredLanguages(
            history: history,
            profile: profile,
          );
          if (preferredLanguages.isNotEmpty) {
            langContextSource = 'listening_history_distribution';
          }
        }
      } catch (e) {
        debugPrint(
          '[RecommendationService] Listening history language inference failed: $e',
        );
      }
    }
    final effectiveLanguage = seedLanguage != 'Unknown'
        ? seedLanguage
        : (preferredLanguages.isNotEmpty ? preferredLanguages.first : '');
    final onboardingArtistsNorm = (profile?.selectedArtists ?? const [])
        .map((a) => SearchDeduplicator.normalizeArtist(a.name))
        .where((a) => a.isNotEmpty)
        .toSet();

    final scoredPool =
        <
          ({
            MusicItem track,
            double score,
            String artistNorm,
            String albumNorm,
            String genreNorm,
            String strategy,
          })
        >[];
    final compatibilityByTrackId = <String, LanguageCompatibility>{};
    final candidateLangCounts = <String, int>{};
    final candidateStrategyCounts = <String, int>{};
    final seenPoolIds = <String>{};
    final seenPoolKeys = <String>{};
    final seenPoolBaseKeys = <String>{};

    bool isValidCandidate(MusicItem track) {
      rawCandidatesCount++;
      final key = SearchDeduplicator.computeRecordingKey(track);
      final baseKey = SearchDeduplicator.computeLanguageAgnosticRecordingKey(
        track,
      );
      final trackIds = extractAllTrackIds(track);
      final normId = _normalizeTrackId(track.id);

      final inQueue =
          queueKeys.contains(key) ||
          queueBaseKeys.contains(baseKey) ||
          trackIds.any(queueIds.contains);
      if (inQueue) {
        duplicatesRemoved++;
        queueExclusions++;
        recordRejection('duplicate_in_queue');
        QueueDiagnostics.logDuplicateRejected(
          track: track,
          duplicateReason: 'Track already present in queue ($normId)',
        );
        return false;
      }

      final inPool =
          seenPoolKeys.contains(key) ||
          seenPoolBaseKeys.contains(baseKey) ||
          trackIds.any(seenPoolIds.contains);
      if (inPool) {
        duplicatesRemoved++;
        recordRejection('duplicate_in_pool');
        QueueDiagnostics.logDuplicateRejected(
          track: track,
          duplicateReason: 'Duplicate candidate in pool ($normId)',
        );
        return false;
      }

      final recentlyRecommended =
          _recentlyRecommendedBaseKeys.containsKey(baseKey) ||
          trackIds.any(_recentlyRecommendedIds.containsKey);
      if (recentlyRecommended) {
        duplicatesRemoved++;
        recentHistoryExclusions++;
        recordRejection('recently_recommended');
        QueueDiagnostics.logDuplicateRejected(
          track: track,
          duplicateReason:
              'Recently recommended within exclusion window ($normId)',
        );
        return false;
      }

      // Reject duplicate uploads or vocal versions sharing the current track's
      // queue song title key (e.g., Male/Female/Reprise versions of the same song).
      final candidateBaseTitle = SearchDeduplicator.queueSongTitleKey(track);
      final candidateArtistNorm = SearchDeduplicator.normalizeArtist(
        track.artist,
      );

      if (currentBaseTitle.isNotEmpty &&
          candidateBaseTitle == currentBaseTitle &&
          (currentBaseTitle.length >= 4 ||
              candidateArtistNorm != currentArtistNorm)) {
        recordRejection('duplicate_version');
        return false;
      }

      if (track.isYoutube) {
        final rawT = (track is Track)
            ? (track.rawTitle ?? track.title)
            : track.title;
        final rawA = (track is Track)
            ? (track.rawArtist ?? track.artist)
            : track.artist;
        final v = YouTubeVideo(
          id: track.id.replaceFirst('youtube_', ''),
          title: track.title,
          channelTitle: track.artist,
          thumbnailUrl: track.imageUrl,
          duration: track.duration,
          viewCount: '',
          rawTitle: rawT,
          rawChannelTitle: rawA,
        );
        if (!isValidAutoplayVideo(v)) return false;

        // Exclude derivative edits (covers, karaoke, fan edits, status clips, etc.)
        final intent = QueryIntent.fromQuery(currentArtist);
        final editType = SearchDeduplicator.detectEditType(v, intent);
        if (editType == EditType.coverSong ||
            editType == EditType.karaokeVersion ||
            editType == EditType.fanEdit ||
            editType == EditType.livePerformance ||
            editType == EditType.compilationMix ||
            editType == EditType.mashupRemake ||
            editType == EditType.nonMusicEntertainment) {
          recordRejection('derivative_edit_${editType.name}');
          return false;
        }
      }

      return true;
    }

    void collectCandidate(
      MusicItem track, {
      required double baseRelevanceScore,
      required String strategy,
      String? genreHint,
    }) {
      if (!isValidCandidate(track)) return;

      // Seed-track language alignment via unified SongLanguageClassifier policy.
      // Evaluate BEFORE reserving seenPoolBaseKeys so a rejected wrong-language
      // variant (e.g., Telugu) can never block the matching Tamil recording.
      final candLangClass = SongLanguageClassifier.classifyItemDetailed(track);
      final langContext = SongLanguageClassifier.resolveLanguageContext(
        explicitLanguage: seedLanguage != 'Unknown' ? seedLanguage : null,
        preferredLanguages: preferredLanguages,
      );
      final compat = SongLanguageClassifier.evaluateCompatibility(
        requestedLanguage: langContext,
        candidate: candLangClass,
      );
      if (langContext != null && compat == LanguageCompatibility.mismatch) {
        recordRejection('language_mismatch_${candLangClass.language}');
        return;
      }

      final key = SearchDeduplicator.computeRecordingKey(track);
      final baseKey = SearchDeduplicator.computeLanguageAgnosticRecordingKey(
        track,
      );
      seenPoolKeys.add(key);
      seenPoolBaseKeys.add(baseKey);
      seenPoolIds.addAll(extractAllTrackIds(track));

      final candArtistNorm = SearchDeduplicator.normalizeArtist(track.artist);
      final candAlbumNorm = (track is Track && track.albumName != null)
          ? track.albumName!.trim().toLowerCase()
          : '';
      final candGenreNorm = (genreHint ?? '').trim().toLowerCase();
      double score = baseRelevanceScore;

      // Track-anchored affinity: modest boost for seed artist, never dominating diversity.
      if (currentArtistNorm.isNotEmpty && candArtistNorm == currentArtistNorm) {
        score += 12.0;
      } else if (candArtistNorm.isNotEmpty) {
        // Gentle diversity reward for introducing distinct artists.
        score += 6.0;
      }

      if (compat == LanguageCompatibility.match) {
        score += candLangClass.certainty == LanguageCertainty.known
            ? verifiedMatchKnownBonus
            : verifiedMatchSupportingBonus;
      } else if (compat == LanguageCompatibility.unknown &&
          langContext != null) {
        score += unknownLanguagePenalty;
      } else if (compat == LanguageCompatibility.ambiguous &&
          langContext != null) {
        score += ambiguousLanguagePenalty;
      } else if (compat == LanguageCompatibility.mismatch) {
        score += mismatchPenalty;
      }

      // Listening-history language distribution bonus (light personalization signal).
      if (candLangClass.hasSupporting && candLangClass.language != null) {
        final distShare = userLangDistribution[candLangClass.language!] ?? 0.0;
        if (distShare > 0.0) {
          score += distShare * userDistributionBonusScale;
        }
      }

      // Secondary language tie-breaker from user profile (only for verified languages).
      if (preferredLanguages.isNotEmpty &&
          candLangClass.hasSupporting &&
          candLangClass.language != null) {
        final langIdx = preferredLanguages.indexWhere(
          (l) => l.toLowerCase() == candLangClass.language!.toLowerCase(),
        );
        if (langIdx == 0) {
          score += 10.0;
        } else if (langIdx > 0) {
          score += 5.0;
        }
      }

      // Onboarding artist preference is a light secondary signal, not a filter.
      if (onboardingArtistsNorm.contains(candArtistNorm)) {
        score += 8.0;
      }

      final detLangLabel =
          (candLangClass.hasSupporting && candLangClass.language != null)
          ? candLangClass.language!
          : 'Unknown';
      compatibilityByTrackId[track.id] = compat;
      candidateLangCounts[detLangLabel] =
          (candidateLangCounts[detLangLabel] ?? 0) + 1;
      candidateStrategyCounts[strategy] =
          (candidateStrategyCounts[strategy] ?? 0) + 1;

      scoredPool.add((
        track: track,
        score: score,
        artistNorm: candArtistNorm,
        albumNorm: candAlbumNorm,
        genreNorm: candGenreNorm,
        strategy: strategy,
      ));
    }

    try {
      // 1. Track-Anchored Primary: YouTube related tracks (supports 11-char IDs,
      // Track.sourceId, and discovery IDs resolved via YouTube search).
      String seedVideoId = currentTrack.id.replaceFirst('youtube_', '');
      if (seedVideoId.length != 11 &&
          currentTrack is Track &&
          currentTrack.sourceId != null &&
          currentTrack.sourceId!.trim().length == 11) {
        seedVideoId = currentTrack.sourceId!.trim();
      }
      if (seedVideoId.length != 11 && currentTrack.title.trim().isNotEmpty) {
        final lookupQuery =
            primaryArtistQuery.isNotEmpty &&
                primaryArtistQuery.toLowerCase() != 'unknown'
            ? '${currentTrack.title} $primaryArtistQuery'
            : currentTrack.title;
        final resolved = await _youtubeRepo
            .search(lookupQuery)
            .timeout(const Duration(seconds: 5), onTimeout: () => const []);
        final bestSeed = resolved
            .where((v) => isLegitimateSong(v) && v.id.length == 11)
            .firstOrNull;
        if (bestSeed != null) {
          seedVideoId = bestSeed.id;
        }
      }

      if (seedVideoId.length == 11) {
        try {
          final seed = YouTubeVideo(
            id: seedVideoId,
            title: currentTrack.title,
            channelTitle: primaryArtistQuery.isNotEmpty
                ? primaryArtistQuery
                : currentTrack.artist,
            thumbnailUrl: currentTrack.imageUrl,
            duration: currentTrack.duration,
            viewCount: '',
          );
          final relatedVideos = await _youtubeRepo
              .getRelatedTracks(seed, limit: limit * 2)
              .timeout(const Duration(seconds: 6), onTimeout: () => const []);
          for (final v in relatedVideos) {
            if (isValidAutoplayVideo(v)) {
              collectCandidate(
                v.toTrack(),
                baseRelevanceScore: 100.0,
                strategy: 'related_tracks',
                genreHint: seedGenreRaw,
              );
            }
          }
        } on TimeoutException catch (e) {
          debugPrint('[RecommendationService] Related tracks timed out: $e');
        } catch (e) {
          debugPrint('[RecommendationService] Related tracks error: $e');
        }
      }

      // Strategy A: Same-artist catalog using extracted primary/collaborator artists
      for (final artistQuery in creditedArtists.take(2)) {
        if (artistQuery.isEmpty ||
            artistQuery.toLowerCase() == 'unknown' ||
            artistQuery.toLowerCase() == 'various artists') {
          continue;
        }
        try {
          final artistTracks = await _youtubeRepo
              .getArtistTracks(
                artistQuery,
                page: 1,
                limit: 5,
                preferredLanguages: preferredLanguages,
              )
              .timeout(const Duration(seconds: 5), onTimeout: () => const []);
          for (final v in artistTracks) {
            if (isValidAutoplayVideo(v)) {
              collectCandidate(
                v.toTrack(reliableArtist: artistQuery),
                baseRelevanceScore: 70.0,
                strategy: 'same_artist',
                genreHint: seedGenreRaw,
              );
            }
          }
        } on TimeoutException catch (e) {
          debugPrint('[RecommendationService] Artist tracks timed out: $e');
        } catch (e) {
          debugPrint('[RecommendationService] Artist tracks error: $e');
        }
      }

      // Tertiary: Same album tracks when album metadata is available
      if (currentTrack is Track &&
          currentTrack.albumName != null &&
          currentTrack.albumName!.isNotEmpty) {
        try {
          final albumTracks = await _youtubeRepo
              .search('$primaryArtistQuery ${currentTrack.albumName}'.trim())
              .timeout(const Duration(seconds: 5), onTimeout: () => const []);
          for (final v in albumTracks) {
            if (isValidAutoplayVideo(v)) {
              collectCandidate(
                v.toTrack(reliableArtist: primaryArtistQuery),
                baseRelevanceScore: 85.0,
                strategy: 'same_album',
                genreHint: seedGenreRaw,
              );
            }
          }
        } on TimeoutException catch (e) {
          debugPrint('[RecommendationService] Album tracks timed out: $e');
        } catch (e) {
          debugPrint('[RecommendationService] Album tracks error: $e');
        }
      }

      // Strategy B: Same genre, different artists (when genre metadata exists)
      if (activeGenre.isNotEmpty) {
        try {
          final langPrefix = effectiveLanguage.isNotEmpty
              ? '$effectiveLanguage '
              : '';
          final genreQuery = '$langPrefix$activeGenre songs'.trim();
          final genreVideos = await _youtubeRepo
              .search(genreQuery)
              .timeout(const Duration(seconds: 5), onTimeout: () => const []);
          for (final v in genreVideos) {
            if (isValidAutoplayVideo(v)) {
              collectCandidate(
                v.toTrack(),
                baseRelevanceScore: 76.0,
                strategy: 'same_genre',
                genreHint: activeGenre,
              );
            }
          }
        } on TimeoutException catch (e) {
          debugPrint('[RecommendationService] Same-genre search timed out: $e');
        } catch (e) {
          debugPrint('[RecommendationService] Same-genre search failed: $e');
        }
      }
    } on TimeoutException catch (e) {
      debugPrint(
        '[RecommendationService] Upcoming queue expansion timed out: $e',
      );
    } catch (e) {
      debugPrint('[RecommendationService] Upcoming queue expansion error: $e');
    }

    // Strategy D: Related artists (bounded, max 2 artists) when pool lacks enough tracks OR artist diversity
    int distinctPoolArtistCount() => scoredPool
        .map((e) => e.artistNorm)
        .where((a) => a.isNotEmpty)
        .toSet()
        .length;

    if ((scoredPool.length < limit || distinctPoolArtistCount() < 3) &&
        primaryArtistQuery.isNotEmpty &&
        primaryArtistQuery.toLowerCase() != 'unknown' &&
        primaryArtistQuery.toLowerCase() != 'various artists') {
      try {
        final matchedArtists = await _artistRepo
            .searchArtists(
              primaryArtistQuery,
              language: seedLanguage != 'Unknown' ? seedLanguage : null,
            )
            .timeout(const Duration(seconds: 3), onTimeout: () => const []);
        final primaryArtist = matchedArtists.firstOrNull;
        if (primaryArtist != null) {
          final related = await _artistRepo
              .getRelatedArtists(primaryArtist.id)
              .timeout(const Duration(seconds: 3), onTimeout: () => const []);
          final relatedCandidates = related
              .where(
                (a) =>
                    SearchDeduplicator.normalizeArtist(a.name) !=
                    currentArtistNorm,
              )
              .take(4)
              .toList();
          if (relatedCandidates.isNotEmpty) {
            final relatedBatches = await Future.wait(
              relatedCandidates.map(
                (rel) => _youtubeRepo
                    .getArtistTracks(
                      rel.name,
                      page: 1,
                      limit: 4,
                      preferredLanguages: preferredLanguages,
                    )
                    .catchError((_) => <YouTubeVideo>[]),
              ),
            );
            for (var idx = 0; idx < relatedCandidates.length; idx++) {
              final rel = relatedCandidates[idx];
              for (final v in relatedBatches[idx]) {
                if (!isValidAutoplayVideo(v)) continue;
                collectCandidate(
                  v.toTrack(reliableArtist: rel.name),
                  baseRelevanceScore: 68.0,
                  strategy: 'related_artist',
                );
              }
            }
          }
        }
      } catch (e) {
        debugPrint(
          '[RecommendationService] Related-artist diversity expansion failed: $e',
        );
      }
    }

    // Strategy C: Same language, related genres (rotated across repeated expansions)
    final relatedGenres = relatedGenresFor(activeGenre);
    if ((scoredPool.length < limit || distinctPoolArtistCount() < 3) &&
        effectiveLanguage.isNotEmpty &&
        relatedGenres.isNotEmpty) {
      final rotatedGenre = relatedGenres[expansionRound % relatedGenres.length];
      try {
        final relGenreQuery = '$effectiveLanguage $rotatedGenre songs';
        final relGenreVideos = await _youtubeRepo
            .search(relGenreQuery)
            .timeout(const Duration(seconds: 5), onTimeout: () => const []);
        for (final v in relGenreVideos) {
          if (isValidAutoplayVideo(v)) {
            collectCandidate(
              v.toTrack(),
              baseRelevanceScore: 62.0,
              strategy: 'related_genre',
              genreHint: rotatedGenre,
            );
          }
        }
      } catch (e) {
        debugPrint(
          '[RecommendationService] Related-genre discovery failed: $e',
        );
      }
    }

    // Strategy E: Broader language-matched discovery (rotates across repeated expansions)
    if ((scoredPool.length < limit || distinctPoolArtistCount() < 3) &&
        effectiveLanguage.isNotEmpty) {
      const broaderQueries = [
        'indie melody songs',
        'latest songs',
        'acoustic love songs',
        'fresh hits songs',
      ];
      final suffix = broaderQueries[expansionRound % broaderQueries.length];
      try {
        final langQuery = '$effectiveLanguage $suffix';
        final langVideos = await _youtubeRepo
            .search(langQuery)
            .timeout(const Duration(seconds: 5), onTimeout: () => const []);
        for (final v in langVideos) {
          if (isValidAutoplayVideo(v)) {
            collectCandidate(
              v.toTrack(),
              baseRelevanceScore: 54.0,
              strategy: 'language_discovery',
            );
          }
        }
      } catch (e) {
        debugPrint(
          '[RecommendationService] Language-matched queue fallback failed: $e',
        );
      }
    }

    // STRICT POLICY: Never fallback to unrelated trending chart songs or arbitrary curated artists!
    if (scoredPool.isEmpty) {
      debugPrint(
        '[AutoplayDiag] seed="${currentTrack.title}" lang=$effectiveLanguage round=$expansionRound '
        'pool=0 selected=0 rejections=$rejectionCounts',
      );
      return const [];
    }

    final int? maxUnknownTracks = effectiveLanguage.isNotEmpty
        ? (limit * 0.20).floor().clamp(1, limit)
        : null;

    final upcoming = selectDiverseUpcoming(
      pool: scoredPool,
      limit: limit,
      maxTracksPerArtist: 2,
      maxUnknownTracks: maxUnknownTracks,
      compatibilityByTrackId: compatibilityByTrackId,
      seedArtistNorm: currentArtistNorm,
      seedAlbumNorm: seedAlbumNorm,
      seedGenreNorm: seedGenreNorm,
    );

    final finalLangCounts = <String, int>{};
    final distinctRecordingKeys = <String>{};
    final distinctSelectedArtists = <String>{};
    for (final item in upcoming) {
      final baseKey = SearchDeduplicator.computeLanguageAgnosticRecordingKey(
        item,
      );
      distinctRecordingKeys.add(baseKey);
      distinctSelectedArtists.add(
        SearchDeduplicator.normalizeArtist(item.artist),
      );
      _recentlyRecommendedBaseKeys[baseKey] = referenceTime;
      for (final id in extractAllTrackIds(item)) {
        _recentlyRecommendedIds[id] = referenceTime;
      }

      final cls = SongLanguageClassifier.classifyItemDetailed(item);
      final label = (cls.hasSupporting && cls.language != null)
          ? cls.language!
          : 'Unknown';
      finalLangCounts[label] = (finalLangCounts[label] ?? 0) + 1;
    }

    debugPrint(
      '[AutoplayDiag] seed="${currentTrack.title}" lang=$effectiveLanguage '
      'seedCertainty=${seedLangClass.certainty.name} source=$langContextSource '
      'userDist=$userLangDistribution round=$expansionRound '
      'raw=$rawCandidatesCount pool=${scoredPool.length} '
      'dupsRemoved=$duplicatesRemoved queueExcl=$queueExclusions '
      'recentExcl=$recentHistoryExclusions '
      'artists=${distinctPoolArtistCount()} '
      'strategies=$candidateStrategyCounts candLangs=$candidateLangCounts '
      'selected=${upcoming.length} '
      'distinctRecordings=${distinctRecordingKeys.length} '
      'distinctArtists=${distinctSelectedArtists.length} '
      'finalLangs=$finalLangCounts '
      'maxUnknown=$maxUnknownTracks rejections=$rejectionCounts',
    );
    return upcoming;
  }

  static List<String> _extractIndividualArtists(String rawArtist) {
    final clean = rawArtist.trim();
    if (clean.isEmpty) return const [];
    final curated = DeezerArtistRepository.findCuratedByName(clean);
    if (curated != null && curated.name.toLowerCase() == clean.toLowerCase()) {
      return [clean];
    }
    final credits = QueryRelevanceEvaluator.extractCreditedArtists(clean);
    final candidates = credits.length > 1 ? credits.skip(1) : credits;
    final seen = <String>{};
    final result = <String>[];
    for (final artist in candidates) {
      final norm = SearchDeduplicator.normalizeArtist(artist);
      if (norm.isNotEmpty && seen.add(norm)) {
        result.add(artist.trim());
      }
    }
    return result;
  }

  final Map<String, _CachedDiscoverFeed> _discoverCache = {};
  final Map<String, Future<DiscoverFeedPageResult>> _inFlightDiscover = {};

  /// Clears cached discover pages (e.g. when user language/artist preferences change).
  void invalidateDiscoverCache() {
    _discoverCache.clear();
  }

  /// Builds up to 3 bounded, preference-aware queries for a discover feed request.
  @visibleForTesting
  static List<String> buildDiscoverQueries(DiscoverFeedRequest request) {
    final langs = request.preferredLanguages
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final artists = request.favouriteArtistNames
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList();
    final sub = (request.subcategory ?? '').trim();
    final queries = <String>[];

    switch (request.category) {
      case DiscoverCategory.charts:
        for (final lang in langs.take(2)) {
          queries.add('$lang top hit songs');
        }
        if (artists.isNotEmpty && queries.length < 3) {
          queries.add('${artists.first} hit songs');
        }
        if (queries.isEmpty) {
          queries.add('trending hit songs');
          queries.add('popular music hits');
        }
      case DiscoverCategory.newReleases:
        for (final artist in artists.take(2)) {
          queries.add('$artist latest songs');
        }
        for (final lang in langs.take(3 - queries.length)) {
          queries.add('$lang new songs');
        }
        if (queries.isEmpty) {
          queries.add('latest hit songs');
          queries.add('new music releases');
        }
      case DiscoverCategory.acoustic:
        final moodTerm = sub.isNotEmpty
            ? sub.toLowerCase()
            : 'acoustic unplugged';
        for (final lang in langs.take(2)) {
          queries.add('$lang $moodTerm songs');
        }
        if (artists.isNotEmpty && queries.length < 3) {
          queries.add('${artists.first} unplugged songs');
        }
        if (queries.isEmpty) {
          queries.add('acoustic unplugged songs');
          queries.add('acoustic guitar cover songs');
        }
      case DiscoverCategory.moods:
        final moodTerm = sub.isNotEmpty ? sub.toLowerCase() : 'chill';
        for (final lang in langs.take(2)) {
          queries.add('$lang $moodTerm songs');
        }
        if (artists.isNotEmpty && queries.length < 3) {
          queries.add('${artists.first} $moodTerm songs');
        }
        if (queries.isEmpty || moodTerm == 'lo-fi' || moodTerm == 'chill') {
          if (queries.length < 3) {
            queries.add('$moodTerm lofi beats');
          }
        }
    }

    return queries.take(3).toList();
  }

  /// Deterministic, transparent scoring for Browse/Discover candidates.
  @visibleForTesting
  static double scoreDiscoverCandidate(
    Track track, {
    required DiscoverFeedRequest request,
  }) {
    double score = 50.0;
    final langs = request.preferredLanguages
        .map((l) => l.trim().toLowerCase())
        .where((l) => l.isNotEmpty)
        .toList();
    final artistsNorm = request.favouriteArtistNames
        .map(SearchDeduplicator.normalizeArtist)
        .where((a) => a.isNotEmpty)
        .toSet();

    final rawTitle = track.rawTitle ?? track.title;
    final candLang = MusicLanguageService.detectLanguage(
      rawTitle,
      artist: track.artist,
    ).toLowerCase();

    if (langs.isNotEmpty && candLang != 'unknown') {
      if (langs.contains(candLang)) {
        score += 25.0;
      } else {
        score -= 30.0;
      }
    }

    final candArtistNorm = SearchDeduplicator.normalizeArtist(track.artist);
    if (artistsNorm.any(
      (a) => candArtistNorm.contains(a) || a.contains(candArtistNorm),
    )) {
      score += 20.0;
    }

    if (track.albumName != null && track.albumName!.trim().isNotEmpty) {
      score += 8.0;
    }
    if (track.imageUrl.trim().isNotEmpty) {
      score += 4.0;
    }

    return score;
  }

  /// Fetches a personalized, paginated, cached discovery feed for [request].
  Future<DiscoverFeedPageResult> getDiscoverFeed(
    DiscoverFeedRequest request,
  ) async {
    final cacheKey = request.buildCacheKey();
    if (!request.forceRefresh && _discoverCache.containsKey(cacheKey)) {
      final cached = _discoverCache[cacheKey]!;
      if (!cached.isExpired(request.category.cacheTtl)) {
        return DiscoverFeedPageResult(
          tracks: cached.result.tracks,
          page: cached.result.page,
          hasMore: cached.result.hasMore,
          fromCache: true,
        );
      }
    }

    if (!request.forceRefresh && _inFlightDiscover.containsKey(cacheKey)) {
      return await _inFlightDiscover[cacheKey]!;
    }

    final future = _executeDiscoverFeed(request, cacheKey);
    _inFlightDiscover[cacheKey] = future;
    try {
      return await future;
    } finally {
      _inFlightDiscover.remove(cacheKey);
    }
  }

  Future<DiscoverFeedPageResult> _executeDiscoverFeed(
    DiscoverFeedRequest request,
    String cacheKey,
  ) async {
    final queries = buildDiscoverQueries(request);
    final seenIds = <String>{...request.excludeTrackIds};
    final seenKeys = <String>{};
    final seenBaseKeys = <String>{};
    final collected = <({Track track, double score})>[];
    final maxPagesToFetch = request.page == 1 ? 2 : 1;
    var currentPage = request.page;
    var anyPageReturned = false;

    for (var attempt = 0; attempt < maxPagesToFetch; attempt++) {
      final batches = await Future.wait<List<YouTubeVideo>>(
        queries.map(
          (q) => _youtubeRepo
              .search(q, page: currentPage)
              .timeout(
                const Duration(seconds: 6),
                onTimeout: () => <YouTubeVideo>[],
              )
              .catchError((_) => <YouTubeVideo>[]),
        ),
      );

      var pageYield = 0;
      for (final batch in batches) {
        for (final v in batch) {
          if (!MusicResultClassifier.isValidMusicTrack(v)) continue;
          final track = v.toTrack();
          final normId = _normalizeTrackId(track.id);
          final key = SearchDeduplicator.computeRecordingKey(track);
          final baseKey =
              SearchDeduplicator.computeLanguageAgnosticRecordingKey(track);
          if (seenIds.contains(normId) ||
              seenKeys.contains(key) ||
              seenBaseKeys.contains(baseKey)) {
            continue;
          }
          final s = scoreDiscoverCandidate(track, request: request);
          // Reject strong language mismatches when preferred languages are set
          if (request.preferredLanguages.isNotEmpty && s < 35.0) {
            continue;
          }
          seenIds.add(normId);
          seenKeys.add(key);
          seenBaseKeys.add(baseKey);
          collected.add((track: track, score: s));
          pageYield++;
        }
      }
      if (pageYield > 0) anyPageReturned = true;
      if (collected.length >= 20 || pageYield == 0) break;
      currentPage++;
    }

    collected.sort((a, b) => b.score.compareTo(a.score));

    // Apply conservative diversity caps (preserving favourite artists)
    final favArtistsNorm = request.favouriteArtistNames
        .map(SearchDeduplicator.normalizeArtist)
        .where((a) => a.isNotEmpty)
        .toSet();
    final albumCounts = <String, int>{};
    final artistCounts = <String, int>{};
    final finalTracks = <MusicItem>[];

    for (final entry in collected) {
      final t = entry.track;
      final albumKey = (t.albumName ?? '').toLowerCase().replaceAll(
        RegExp(r'[^a-z0-9]'),
        '',
      );
      final artistKey = SearchDeduplicator.normalizeArtist(t.artist);
      final isFav = favArtistsNorm.any(
        (a) => artistKey.contains(a) || a.contains(artistKey),
      );
      final maxForArtist = isFav ? 4 : 3;

      if (albumKey.isNotEmpty && (albumCounts[albumKey] ?? 0) >= 2) continue;
      if (artistKey.isNotEmpty &&
          (artistCounts[artistKey] ?? 0) >= maxForArtist) {
        continue;
      }

      if (albumKey.isNotEmpty) {
        albumCounts[albumKey] = (albumCounts[albumKey] ?? 0) + 1;
      }
      if (artistKey.isNotEmpty) {
        artistCounts[artistKey] = (artistCounts[artistKey] ?? 0) + 1;
      }
      finalTracks.add(t);
    }

    final result = DiscoverFeedPageResult(
      tracks: finalTracks,
      page: currentPage,
      hasMore: anyPageReturned && finalTracks.isNotEmpty,
      fromCache: false,
    );
    _discoverCache[cacheKey] = _CachedDiscoverFeed(result, DateTime.now());
    return result;
  }
}
