import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/core/audio/playback_experience_config.dart';
import 'package:Miee/core/audio/playback_experience_providers.dart';
import 'package:Miee/features/youtube/domain/song_language_classifier.dart';
import 'package:Miee/shared/models/track.dart';

Track _t({
  required String id,
  required String title,
  required String artist,
  String? sourceId,
  String? expectedLanguage,
}) {
  return Track(
    id: id,
    title: title,
    artist: artist,
    sourceId: sourceId,
    expectedLanguage: expectedLanguage,
    languageCertainty:
        expectedLanguage != null ? LanguageCertainty.known : null,
    duration: '3:30',
    imageUrl: '',
    filePath: 'https://www.youtube.com/watch?v=$id',
    sourceProvider: 'youtube',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Batch 5 — Audio Quality & Crossfade Configuration', () {
    test(
        'A1–A3. Default quality is Automatic, parses storage keys safely, and notifies listener',
        () async {
      AudioQualityPreference? applied;
      final notifier = PlaybackExperienceNotifier(
        onQualityChanged: (q) => applied = q,
      );

      expect(notifier.state.audioQuality, AudioQualityPreference.automatic);
      expect(applied, AudioQualityPreference.automatic);

      await notifier.setAudioQuality(AudioQualityPreference.low);
      expect(notifier.state.audioQuality, AudioQualityPreference.low);
      expect(applied, AudioQualityPreference.low);

      expect(
        AudioQualityPreference.fromStorageKey('high'),
        AudioQualityPreference.high,
      );
      expect(
        AudioQualityPreference.fromStorageKey('invalid_value'),
        AudioQualityPreference.automatic,
      );

      notifier.dispose();
    });

    test(
        'C13–C14. Crossfade options normalize cleanly and enable/disable via duration',
        () async {
      int? appliedSec;
      final notifier = PlaybackExperienceNotifier(
        onCrossfadeChanged: (s) => appliedSec = s,
      );

      expect(notifier.state.crossfadeEnabled, isFalse);
      expect(notifier.state.crossfadeDurationSeconds, 0);

      await notifier.setCrossfadeDurationSeconds(5);
      expect(notifier.state.crossfadeEnabled, isTrue);
      expect(kCrossfadeDurationOptions.contains(appliedSec), isTrue);

      await notifier.setCrossfadeDurationSeconds(0);
      expect(notifier.state.crossfadeEnabled, isFalse);
      expect(appliedSec, 0);

      expect(normalizeCrossfadeDurationSeconds(-3), 0);
      expect(normalizeCrossfadeDurationSeconds(20), 10);
      expect(normalizeCrossfadeDurationSeconds(4), 4);

      notifier.dispose();
    });
  });

  group('Batch 5 — Smart Shuffle Planner', () {
    test(
        'D21–D26. Preserves active track & originals, inserts diverse unique recs adaptively, and strips cleanly on switch back',
        () {
      final originals = [
        _t(
          id: 'orig_0',
          title: 'Active Song',
          artist: 'Artist A',
          expectedLanguage: 'Tamil',
        ),
        _t(
          id: 'orig_1',
          title: 'Manual Song 1',
          artist: 'Artist B',
          expectedLanguage: 'Tamil',
        ),
        _t(
          id: 'orig_2',
          title: 'Manual Song 2',
          artist: 'Artist C',
          expectedLanguage: 'English',
        ),
      ];
      final recPool = [
        // Duplicate of orig_1 across providers (must NOT be inserted).
        _t(
          id: 'itunes_dup',
          title: 'Manual Song 1',
          artist: 'Artist B',
          sourceId: 'orig_1',
        ),
        // Eligible Tamil recommendation.
        _t(
          id: 'rec_tam',
          title: 'Fresh Tamil Hit',
          artist: 'Artist D',
          expectedLanguage: 'Tamil',
        ),
        // Eligible English recommendation.
        _t(
          id: 'rec_eng',
          title: 'Fresh English Hit',
          artist: 'Artist E',
          expectedLanguage: 'English',
        ),
      ];

      final plan = SmartShufflePlanner.build(
        originalQueue: originals,
        currentIndex: 0,
        recommendationPool: recPool,
        preferredLanguages: const ['Tamil', 'English'],
      );

      expect(plan.queue.first.id, 'orig_0'); // Active track preserved first.
      expect(plan.queue.any((t) => t.id == 'orig_1'), isTrue);
      expect(plan.queue.any((t) => t.id == 'orig_2'), isTrue);
      expect(plan.queue.any((t) => t.id == 'itunes_dup'), isFalse);
      expect(plan.insertedCount, 2);

      // Switching back to normal shuffle removes only unplayed recommended items.
      final restored = SmartShufflePlanner.stripRecommendations(
        queue: plan.queue,
        currentIndex: 0,
        recommendedKeys: plan.recommendedKeys,
      );
      expect(
          restored.map((t) => t.id).toList(), ['orig_0', 'orig_1', 'orig_2']);
    });

    test('D29. Empty recommendation pool returns original queue intact', () {
      final originals = [
        _t(id: 'o1', title: 'Track 1', artist: 'A'),
        _t(id: 'o2', title: 'Track 2', artist: 'B'),
      ];
      final plan = SmartShufflePlanner.build(
        originalQueue: originals,
        currentIndex: 0,
        recommendationPool: const [],
      );
      expect(plan.insertedCount, 0);
      expect(plan.queue.map((t) => t.id).toList(), ['o1', 'o2']);
    });
  });
}
