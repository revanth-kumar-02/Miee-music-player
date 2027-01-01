import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/recommendations/data/radio_service.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/recommendation_session.dart';
import 'package:Miee/shared/models/track.dart';

Track _track({
  required String id,
  required String title,
  required String artist,
  String? albumName = 'Tamil Beats',
  String duration = '3:30',
  String? sourceId,
  String? rawTitle,
  String? rawArtist,
  bool isYoutube = true,
}) {
  return Track(
    id: isYoutube ? 'youtube_$id' : id,
    title: title,
    artist: artist,
    imageUrl: 'https://example.com/$id.jpg',
    duration: duration,
    albumName: albumName,
    sourceId: sourceId,
    rawTitle: rawTitle ?? title,
    rawArtist: rawArtist ?? artist,
    sourceProvider: isYoutube ? 'youtube' : 'itunes',
  );
}

ListeningEvent _event({
  required String id,
  required String trackId,
  required String title,
  required String artist,
  required DateTime timestamp,
  int durationSec = 210,
  int listenedSec = 190,
  String language = 'Tamil',
}) {
  final ratio = durationSec > 0 ? (listenedSec / durationSec) : 0.0;
  return ListeningEvent(
    id: id,
    trackId: trackId,
    title: title,
    artist: artist,
    source: 'youtube',
    timestamp: timestamp,
    durationSec: durationSec,
    listenedSec: listenedSec,
    completionRatio: ratio,
    language: language,
  );
}

void main() {
  final baseNow = DateTime(2027, 1, 1, 12, 0, 0);

  group('Batch 4.2 — Session Management', () {
    late RecommendationService service;

    setUp(() {
      service = RecommendationService();
      service.clearRecentRecommendations();
    });

    test(
        'manual playback creates a new session and manual replay creates a distinct session',
        () {
      final seedA = _track(
        id: 'seedA000001',
        title: 'Kanave Kanave (Tamil)',
        artist: 'Anirudh Ravichander',
      );

      final first = service.startNewSession(seedA, now: baseNow);
      expect(first.triggerReason, RecommendationTriggerReason.manualPlayback);
      expect(first.seedTrack.id, seedA.id);
      expect(first.generationRound, 0);

      final replay = service.startNewSession(
        seedA,
        now: baseNow.add(const Duration(hours: 1)),
      );
      expect(replay.triggerReason, RecommendationTriggerReason.manualReplay);
      expect(replay.sessionId, isNot(first.sessionId));
      expect(replay.seedTrack.id, seedA.id);
    });

    test(
        'automatic continuation retains existing session ID and increments round',
        () async {
      final seed = _track(
        id: 'seedC000001',
        title: 'Munbe Vaa (Tamil)',
        artist: 'A.R. Rahman',
      );
      final s1 = service.startNewSession(seed, now: baseNow);

      final pool = [
        _track(
            id: 'cand0000001',
            title: 'Vaseegara (Tamil)',
            artist: 'Harris Jayaraj'),
        _track(
            id: 'cand0000002', title: 'Uyire (Tamil)', artist: 'A.R. Rahman'),
        _track(
            id: 'cand0000003',
            title: 'Nenjukkul Peidhidum (Tamil)',
            artist: 'Harris Jayaraj'),
      ];

      final continued = service.getOrContinueSession(seed, now: baseNow);
      expect(continued.sessionId, s1.sessionId);

      final round1 = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        candidatePoolOverride: pool,
        limit: 2,
        now: baseNow,
      );
      expect(round1.length, 2);
      expect(service.activeSession?.sessionId, s1.sessionId);
      expect(service.activeSession?.generationRound, 1);

      final round2 = await service.getUpcomingQueueRecommendations(
        currentTrack: round1.first,
        currentQueue: [seed, ...round1],
        candidatePoolOverride: pool,
        limit: 1,
        now: baseNow.add(const Duration(minutes: 5)),
      );
      expect(service.activeSession?.sessionId, s1.sessionId);
      expect(service.activeSession?.generationRound, 2);
      expect(round2.length, 1);
      expect(
        round1.map((t) => t.id),
        isNot(contains(round2.first.id)),
      );
    });

    test('manual queue addition is recorded on active session', () {
      final seed = _track(
          id: 'seedM000001',
          title: 'Poongatre (Tamil)',
          artist: 'Yuvan Shankar Raja');
      final manual = _track(
          id: 'man00000001',
          title: 'Oru Naalil (Tamil)',
          artist: 'Yuvan Shankar Raja');
      service.startNewSession(seed, now: baseNow);
      service.recordManualQueueAddition(manual);
      expect(
        service.activeSession?.manualEntryKeys,
        contains(RadioService.extractBaseRadioTitleKey(manual.title)),
      );
    });
  });

  group('Batch 4.2 — Freshness, Deduplication & Limited-Pool Fallback', () {
    late RecommendationService service;

    setUp(() {
      service = RecommendationService();
      service.clearRecentRecommendations();
    });

    test(
        'manual replay 1 hour later generates fresh tracks instead of reusing prior queue',
        () async {
      final seed = _track(
          id: 'seedR000001',
          title: 'Song Alpha (Tamil)',
          artist: 'Anirudh Ravichander');
      final pool = [
        _track(
            id: 'f0000000001',
            title: 'Fresh Song One (Tamil)',
            artist: 'Harris Jayaraj'),
        _track(
            id: 'f0000000002',
            title: 'Fresh Song Two (Tamil)',
            artist: 'Yuvan Shankar Raja'),
        _track(
            id: 'f0000000003',
            title: 'Fresh Song Three (Tamil)',
            artist: 'Santhosh Narayanan'),
        _track(
            id: 'f0000000004',
            title: 'Fresh Song Four (Tamil)',
            artist: 'GV Prakash Kumar'),
      ];

      final q1 = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        triggerReason: RecommendationTriggerReason.manualPlayback,
        candidatePoolOverride: pool,
        limit: 2,
        now: baseNow,
      );
      expect(q1.length, 2);

      // Replay the exact same seed 1 hour later (well inside 24h freshness window)
      final q2 = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        triggerReason: RecommendationTriggerReason.manualReplay,
        candidatePoolOverride: pool,
        limit: 2,
        now: baseNow.add(const Duration(hours: 1)),
      );
      expect(q2.length, 2);
      final q1Ids = q1.map((t) => t.id).toSet();
      final q2Ids = q2.map((t) => t.id).toSet();
      expect(q1Ids.intersection(q2Ids), isEmpty);
      expect(service.lastDiagnostics?.isFreshQueue, isTrue);
    });

    test(
        'deduplicates alternate uploads and different provider IDs for same recording',
        () async {
      final seed = _track(
          id: 'seedD000001',
          title: 'Beer Song (Tamil)',
          artist: 'Dhibu Ninan Thomas');
      final pool = [
        _track(
            id: 'dup00000001',
            title: 'Alaakaa Loova (Tamil)',
            artist: 'Dhanush'),
        _track(
          id: 'dup00000002',
          title: 'Alaakaa Loova Lyrical (Tamil)',
          artist: 'Echo Haven',
          sourceId: 'dup00000001',
        ),
        _track(
          id: 'dup00000003',
          title: 'Alaakaa Loova (Slowed + Reverb)',
          artist: 'Cricxter',
        ),
        _track(
          id: 'uniq0000001',
          title: 'Kanimaa (Tamil)',
          artist: 'Santhosh Narayanan',
        ),
      ];

      final result = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        candidatePoolOverride: pool,
        limit: 5,
        now: baseNow,
      );
      final baseTitles = result
          .map((t) => RadioService.extractBaseRadioTitleKey(t.title))
          .toList();
      expect(baseTitles.where((k) => k == 'alaakaa loova').length, 1);
      expect(baseTitles, contains('kanimaa'));
    });

    test(
        'excludes recently played tracks within 6 hours and falls back gracefully on tiny pool',
        () async {
      final seed = _track(
          id: 'seedP000001',
          title: 'Main Theme (Tamil)',
          artist: 'A.R. Rahman');
      final playedTrack = _track(
          id: 'play0000001',
          title: 'Played Earlier (Tamil)',
          artist: 'Yuvan Shankar Raja');
      final freshTrack = _track(
          id: 'fresh000001',
          title: 'Brand New Song (Tamil)',
          artist: 'Harris Jayaraj');

      final signals = RecommendationFeedbackSignals(
        history: [
          _event(
            id: 'ev1',
            trackId: 'play0000001',
            title: 'Played Earlier (Tamil)',
            artist: 'Yuvan Shankar Raja',
            timestamp: baseNow.subtract(const Duration(hours: 2)),
          ),
        ],
      );

      final result = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        candidatePoolOverride: [playedTrack, freshTrack],
        feedbackSignals: signals,
        limit: 1,
        now: baseNow,
      );
      expect(result.length, 1);
      expect(result.first.id, freshTrack.id);
      expect(service.lastDiagnostics?.recentPlaybackExclusions, 1);

      // Tiny pool where only the recently played track exists -> fallback instead of empty
      final fallbackResult = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        candidatePoolOverride: [playedTrack],
        feedbackSignals: signals,
        limit: 1,
        now: baseNow,
      );
      expect(fallbackResult.length, 1);
      expect(service.lastDiagnostics?.olderCandidatesReused, greaterThan(0));
      expect(service.lastDiagnostics?.isFreshQueue, isFalse);
    });
  });

  group('Batch 4.2 — Personalization, Feedback & Music Filtering', () {
    late RecommendationService service;

    setUp(() {
      service = RecommendationService();
      service.clearRecentRecommendations();
    });

    test(
        'liked, saved album, followed artist, and completed plays outrank neutral candidates',
        () async {
      final seed = _track(
          id: 'seedS000001', title: 'Seed Song (Tamil)', artist: 'A.R. Rahman');
      final boosted = _track(
        id: 'boost000001',
        title: 'Fav Song (Tamil)',
        artist: 'Anirudh Ravichander',
        albumName: 'Saved Album',
      );
      final neutral = _track(
        id: 'neut0000001',
        title: 'Ordinary Song (Tamil)',
        artist: 'Harris Jayaraj',
        albumName: 'Other Album',
      );

      final signals = RecommendationFeedbackSignals(
        likedTrackKeys: {RadioService.extractBaseRadioTitleKey(boosted.title)},
        savedAlbumKeys: {'saved album'},
        followedArtistKeys: {'anirudh ravichander'},
        genrePreferences: {'melody': 8.0},
        history: [
          _event(
            id: 'h1',
            trackId: 'old_boost',
            title: 'Fav Song (Tamil)',
            artist: 'Anirudh Ravichander',
            timestamp: baseNow.subtract(const Duration(days: 2)),
            listenedSec: 205,
            durationSec: 210,
          ),
        ],
      );

      final result = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        candidatePoolOverride: [neutral, boosted],
        feedbackSignals: signals,
        limit: 2,
        now: baseNow,
      );
      expect(result.first.id, boosted.id);
    });

    test(
        'repeated early skips penalize track while single accidental skip and interruption do not',
        () {
      final seed = _track(
          id: 'seedK000001',
          title: 'Seed Track (Tamil)',
          artist: 'Seed Artist');
      final skippedTwice = _track(
          id: 'sk200000001', title: 'Skip Twice (Tamil)', artist: 'Bad Artist');
      final skippedOnce = _track(
          id: 'sk100000001', title: 'Skip Once (Tamil)', artist: 'Fine Artist');
      final interrupted = _track(
          id: 'int00000001',
          title: 'Interrupted Track (Tamil)',
          artist: 'Call Artist');

      service.startNewSession(seed, now: baseNow);
      service.recordSessionSkip(skippedTwice);
      service.recordSessionSkip(skippedTwice);
      service.recordSessionSkip(skippedOnce);
      service.recordSessionSkip(interrupted, isInterruption: true);
      service.recordSessionSkip(interrupted, isInterruption: true);

      final signals = RecommendationFeedbackSignals(
        sessionSkipCountsByTrack: {
          RadioService.extractBaseRadioTitleKey(skippedTwice.title): 2,
          RadioService.extractBaseRadioTitleKey(skippedOnce.title): 1,
        },
      );
      expect(
        signals.repeatedEarlySkippedTrackKeys,
        contains(RadioService.extractBaseRadioTitleKey(skippedTwice.title)),
      );
      expect(
        signals.repeatedEarlySkippedTrackKeys,
        isNot(
            contains(RadioService.extractBaseRadioTitleKey(skippedOnce.title))),
      );
      expect(
        service.activeSession?.skippedKeys,
        isNot(
            contains(RadioService.extractBaseRadioTitleKey(interrupted.title))),
      );
    });

    test('rejects non-music uploads and caps one artist to preserve diversity',
        () async {
      final seed = _track(
          id: 'seedQ000001', title: 'Hero Song (Tamil)', artist: 'A.R. Rahman');
      final pool = [
        _track(
            id: 'r0000000001',
            title: 'Australian Couple React to Hero Song',
            artist: 'React Channel'),
        _track(
            id: 'r0000000002',
            title: 'Best of 2026 - Video Playlist Jukebox',
            artist: 'Sony Music South',
            duration: '45:00'),
        _track(
            id: 'a0000000001',
            title: 'Track One (Tamil)',
            artist: 'Anirudh Ravichander'),
        _track(
            id: 'a0000000002',
            title: 'Track Two (Tamil)',
            artist: 'Anirudh Ravichander'),
        _track(
            id: 'a0000000003',
            title: 'Track Three (Tamil)',
            artist: 'Anirudh Ravichander'),
        _track(
            id: 'b0000000001',
            title: 'Track Four (Tamil)',
            artist: 'Harris Jayaraj'),
      ];

      final result = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        candidatePoolOverride: pool,
        limit: 5,
        now: baseNow,
      );
      expect(result.any((t) => t.title.contains('React')), isFalse);
      expect(result.any((t) => t.title.contains('Jukebox')), isFalse);
      expect(
        result.where((t) => t.artist == 'Anirudh Ravichander').length,
        lessThanOrEqualTo(2),
      );
      expect(result.any((t) => t.artist == 'Harris Jayaraj'), isTrue);
      expect(service.lastDiagnostics?.nonMusicRejectedCount, greaterThan(0));
    });
  });
}
