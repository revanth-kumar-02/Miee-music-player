import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/onboarding/providers/onboarding_providers.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/recommendations/domain/discover_category.dart';
import 'package:Miee/features/recommendations/domain/music_language_service.dart';
import 'package:Miee/features/recommendations/domain/recommendation_scorer.dart';
import 'package:Miee/features/recommendations/domain/user_taste_profile.dart';
import 'package:Miee/features/youtube/domain/song_language_classifier.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('A. Onboarding & Primary Language Preference Resolution', () {
    test('determines most-selected language across Tamil, Telugu, and Hindi', () {
      for (final target in const ['Tamil', 'Telugu', 'Hindi']) {
        final pref = MusicLanguageService.resolvePrimaryPreference(
          history: const [],
          onboardingSelectionCounts: {
            target: 3,
            'English': 1,
          },
        );
        expect(pref.hasPreference, isTrue);
        expect(pref.primaryLanguages, equals([target]));
        expect(pref.secondaryLanguages, equals(['English']));
      }
    });

    test('preserves tied primary languages without arbitrary selection', () {
      final pref = MusicLanguageService.resolvePrimaryPreference(
        history: const [],
        onboardingSelectionCounts: const {
          'Tamil': 2,
          'Telugu': 2,
          'Hindi': 1,
        },
      );
      expect(pref.hasPreference, isTrue);
      expect(pref.hasTie, isTrue);
      expect(pref.primaryLanguages, containsAll(['Tamil', 'Telugu']));
      expect(pref.secondaryLanguages, equals(['Hindi']));
    });

    test('returns none when no language preference or history exists', () {
      final pref = MusicLanguageService.resolvePrimaryPreference(
        history: const [],
        profile: null,
        onboardingSelectionCounts: const {},
      );
      expect(pref.hasPreference, isFalse);
      expect(pref.primaryLanguages, isEmpty);
    });

    test('never derives primary language from selected artists', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(onboardingNotifierProvider.notifier);
      // Select Tamil-associated artists without selecting any language filter
      notifier.toggleArtist(const ArtistModel(
        id: '491',
        name: 'A. R. Rahman',
        imageUrl: '',
        languages: ['Tamil', 'Hindi'],
      ));
      notifier.toggleArtist(const ArtistModel(
        id: '1516162',
        name: 'Anirudh Ravichander',
        imageUrl: '',
        languages: ['Tamil'],
      ));

      final ordered = container
          .read(onboardingNotifierProvider)
          .resolveOrderedPreferredLanguages();
      expect(ordered, isEmpty);
    });

    test('persists and restores preferredLanguages through UserProfile serialization', () {
      final profile = UserProfile(
        uid: 'u1',
        displayName: 'Test',
        email: 't@example.com',
        preferredLanguages: const ['Tamil', 'English'],
        onboardingCompleted: true,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 12, 16),
      );
      final restored = UserProfile.fromMap('u1', profile.toMap());
      expect(restored.preferredLanguages, equals(['Tamil', 'English']));

      final resolved = MusicLanguageService.resolvePrimaryPreference(
        history: const [],
        profile: restored,
      );
      expect(resolved.primaryLanguages, equals(['Tamil']));
      expect(resolved.secondaryLanguages, equals(['English']));
    });
  });

  group('C. Track-Level Language Certainty (Alaakaa Loova architecture check)', () {
    test('classifies Tamil, Tamil Unplugged, Hindi, Telugu, and untagged versions accurately', () {
      final tamilOrig = SongLanguageClassifier.classifyTextDetailed(
        title: 'Alaakaa Loova [Tamil]',
        artistHint: 'Sai Abhyankkar',
      );
      final tamilUnplugged = SongLanguageClassifier.classifyTextDetailed(
        title: 'Alaakaa Loova (Tamil Unplugged)',
        artistHint: 'Sai Abhyankkar',
      );
      final hindiDub = SongLanguageClassifier.classifyTextDetailed(
        title: 'Alaakaa Loova [Hindi]',
        artistHint: 'Sai Abhyankkar',
      );
      final teluguDub = SongLanguageClassifier.classifyTextDetailed(
        title: 'Alaakaa Loova [Telugu]',
        artistHint: 'Sai Abhyankkar',
      );
      final untagged = SongLanguageClassifier.classifyTextDetailed(
        title: 'Alaakaa Loova',
        artistHint: 'Sai Abhyankkar',
      );

      expect(tamilOrig.language, equals('Tamil'));
      expect(tamilOrig.certainty, equals(LanguageCertainty.known));
      expect(tamilUnplugged.language, equals('Tamil'));
      expect(tamilUnplugged.certainty, equals(LanguageCertainty.known));
      expect(hindiDub.language, equals('Hindi'));
      expect(hindiDub.certainty, equals(LanguageCertainty.known));
      expect(teluguDub.language, equals('Telugu'));
      expect(teluguDub.certainty, equals(LanguageCertainty.known));
      expect(untagged.language, isNull);
      expect(untagged.certainty, equals(LanguageCertainty.unknown));
    });
  });

  group('D. Language-First Ranking & Cache Ordering', () {
    test('Tamil song from unselected artist outranks Hindi song from favourite artist', () {
      const scorer = RecommendationScorer();
      final tasteProfile = UserTasteProfile(
        userId: 'u1',
        artistAffinities: const {
          'favourite composer': 0.99,
          'unselected indie artist': 0.50,
        },
        languageAffinities: const {},
        lastUpdated: DateTime(2026, 12, 16),
        eventsProcessedCount: 10,
      );

      const unselectedTamil = Track(
        id: 't_tamil',
        title: 'Indie Breeze (Tamil)',
        artist: 'Unselected Indie Artist',
        duration: '3:30',
        filePath: '',
        imageUrl: '',
      );
      const favouriteHindi = Track(
        id: 't_hindi',
        title: 'Bollywood Hit [Hindi]',
        artist: 'Favourite Composer',
        duration: '3:30',
        filePath: '',
        imageUrl: '',
      );
      const unknownTrack = Track(
        id: 't_unknown',
        title: 'Untitled Demo',
        artist: 'Unselected Indie Artist',
        duration: '3:30',
        filePath: '',
        imageUrl: '',
      );

      final tamilScore = scorer.scoreCandidate(
        track: unselectedTamil,
        tasteProfile: tasteProfile,
        preferredLanguages: const ['Tamil'],
        chartRanks: const {},
        recentHistory: const [],
      );
      final hindiScore = scorer.scoreCandidate(
        track: favouriteHindi,
        tasteProfile: tasteProfile,
        preferredLanguages: const ['Tamil'],
        chartRanks: const {},
        recentHistory: const [],
      );
      final unknownScore = scorer.scoreCandidate(
        track: unknownTrack,
        tasteProfile: tasteProfile,
        preferredLanguages: const ['Tamil'],
        chartRanks: const {},
        recentHistory: const [],
      );

      expect(tamilScore.totalScore, greaterThan(hindiScore.totalScore));
      expect(tamilScore.totalScore, greaterThan(unknownScore.totalScore));
      expect(unknownScore.languageScore, equals(0.0));
    });

    test('DiscoverFeedRequest cache key preserves language priority order', () {
      const reqTamilFirst = DiscoverFeedRequest(
        category: DiscoverCategory.charts,
        preferredLanguages: ['Tamil', 'Hindi'],
      );
      const reqHindiFirst = DiscoverFeedRequest(
        category: DiscoverCategory.charts,
        preferredLanguages: ['Hindi', 'Tamil'],
      );

      expect(
        reqTamilFirst.buildCacheKey(),
        isNot(equals(reqHindiFirst.buildCacheKey())),
      );
    });
  });
}
