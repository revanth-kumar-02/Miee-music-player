import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/recommendation_session.dart';
import 'package:Miee/shared/models/track.dart';

Track _track({
  required String id,
  required String title,
  required String artist,
  String duration = '3:40',
}) {
  return Track(
    id: 'youtube_$id',
    title: title,
    artist: artist,
    imageUrl: 'https://example.com/$id.jpg',
    duration: duration,
    albumName: 'Tamil Collection',
    sourceProvider: 'youtube',
    sourceId: id,
  );
}

UserProfile _profile(String uid) => UserProfile(
      uid: uid,
      email: '$uid@example.com',
      displayName: uid,
      username: uid,
      preferredLanguages: const ['Tamil'],
      selectedArtists: const [],
      onboardingCompleted: true,
      createdAt: DateTime(2027, 1, 1),
      updatedAt: DateTime(2027, 1, 1),
    );

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_batch43_hive_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    await Hive.box<dynamic>(HiveBoxes.preferences).clear();
  });

  group('Batch 4.3 — Long-Session Smart Shuffle Freshness', () {
    test(
        '4-hour simulation (6:30 PM -> 10:32 PM) does not recycle earlier songs across refills or app restart',
        () async {
      final startTime = DateTime(2027, 1, 1, 18, 30); // 6:30 PM
      final seed = _track(
        id: 'beer0000001',
        title: 'Beer Song (Tamil)',
        artist: 'Dhibu Ninan Thomas',
      );
      final userA = _profile('user_a');

      // Deterministic 30-song Tamil pool (diverse real-world artists so all pass authenticity filters)
      final artists = [
        'A.R. Rahman',
        'Anirudh Ravichander',
        'Yuvan Shankar Raja',
        'Harris Jayaraj',
        'Santhosh Narayanan',
        'GV Prakash Kumar',
      ];
      final fullPool = List<Track>.generate(
        30,
        (i) => _track(
          id: 'song_${i.toString().padLeft(6, '0')}',
          title: 'Distinct Melody ${i + 1} (Tamil)',
          artist: artists[i % artists.length],
        ),
      );

      final session1Service = RecommendationService();
      session1Service.clearRecentRecommendations();

      final recommendedAcross4Hours = <String>{};
      final currentQueue = <Track>[seed];
      var cursorTime = startTime;

      // Simulate 4 refill rounds across the first 2 hours
      for (var round = 0; round < 4; round++) {
        final batch = await session1Service.getUpcomingQueueRecommendations(
          currentTrack: currentQueue.last,
          currentQueue: currentQueue,
          profile: userA,
          candidatePoolOverride: fullPool,
          limit: 5,
          now: cursorTime,
        );
        expect(batch, isNotEmpty);
        for (final t in batch) {
          expect(
            recommendedAcross4Hours.add(t.id),
            isTrue,
            reason: 'Song ${t.title} repeated in round $round',
          );
          currentQueue.add(t as Track);
        }
        cursorTime = cursorTime.add(const Duration(minutes: 30));
      }

      // Simulate cold app restart 4 hours after initial session (10:32 PM)
      final restartTime = DateTime(2027, 1, 1, 22, 32);
      final restartedService = RecommendationService();
      restartedService.loadPersistedMemory(uid: userA.uid, now: restartTime);

      final freshAfterRestart =
          await restartedService.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        profile: userA,
        triggerReason: RecommendationTriggerReason.manualReplay,
        candidatePoolOverride: fullPool,
        limit: 5,
        now: restartTime,
      );

      expect(freshAfterRestart, isNotEmpty);
      expect(restartedService.lastDiagnostics?.isFreshQueue, isTrue);
      for (final t in freshAfterRestart) {
        expect(
          recommendedAcross4Hours.contains(t.id),
          isFalse,
          reason:
              'Previously recommended song ${t.title} recycled after app restart!',
        );
      }
      expect(recommendedAcross4Hours.length + freshAfterRestart.length, 25);
    });

    test('prefers smaller fresh queue over backfilling stale recycled songs',
        () async {
      final now = DateTime(2027, 1, 1, 19, 0);
      final seed = _track(
        id: 'seed_small1',
        title: 'Main Track (Tamil)',
        artist: 'A.R. Rahman',
      );
      final pool = [
        _track(
          id: 'sm000000001',
          title: 'Song One (Tamil)',
          artist: 'Anirudh Ravichander',
        ),
        _track(
          id: 'sm000000002',
          title: 'Song Two (Tamil)',
          artist: 'Harris Jayaraj',
        ),
        _track(
          id: 'sm000000003',
          title: 'Song Three (Tamil)',
          artist: 'Yuvan Shankar Raja',
        ),
      ];

      final service = RecommendationService();
      final r1 = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        profile: _profile('user_small'),
        candidatePoolOverride: pool,
        limit: 2,
        now: now,
      );
      expect(r1.length, 2);

      // Only 1 fresh track remains — must return 1 fresh track instead of backfilling old songs!
      final r2 = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        profile: _profile('user_small'),
        candidatePoolOverride: pool,
        limit: 5,
        now: now.add(const Duration(minutes: 20)),
      );
      expect(r2.length, 1);
      expect(service.lastDiagnostics?.isFreshQueue, isTrue);
      expect(service.lastDiagnostics?.olderCandidatesReused, 0);
    });

    test('recommendation memory is strictly isolated between user accounts',
        () async {
      final now = DateTime(2027, 1, 1, 20, 0);
      final seed = _track(
        id: 'seed_iso001',
        title: 'Seed Song (Tamil)',
        artist: 'A.R. Rahman',
      );
      final pool = [
        _track(
          id: 'iso00000001',
          title: 'Shared Hit One (Tamil)',
          artist: 'Anirudh Ravichander',
        ),
        _track(
          id: 'iso00000002',
          title: 'Shared Hit Two (Tamil)',
          artist: 'Harris Jayaraj',
        ),
      ];

      final service = RecommendationService();
      final user1Batch = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        profile: _profile('alice'),
        candidatePoolOverride: pool,
        limit: 2,
        now: now,
      );
      expect(user1Batch.length, 2);

      // Switching to a different user must NOT exclude Alice's recommended songs.
      final user2Batch = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        profile: _profile('bob'),
        candidatePoolOverride: pool,
        limit: 2,
        now: now.add(const Duration(minutes: 5)),
      );
      expect(user2Batch.length, 2);
      expect(service.lastDiagnostics?.isFreshQueue, isTrue);
    });

    test(
        'extractVersionAwareTitleKey keeps genuine alternate versions distinct',
        () {
      expect(
        RecommendationService.extractVersionAwareTitleKey(
          'Munbe Vaa (Official Video)',
        ),
        'munbe vaa',
      );
      expect(
        RecommendationService.extractVersionAwareTitleKey(
          'Munbe Vaa (Acoustic)',
        ),
        'munbe vaa|acoustic',
      );
      expect(
        RecommendationService.extractVersionAwareTitleKey(
          'Munbe Vaa (Remix)',
        ),
        'munbe vaa|remix',
      );
      expect(
        RecommendationService.extractVersionAwareTitleKey(
          'Munbe Vaa (Live)',
        ),
        'munbe vaa|live',
      );
    });
  });
}
