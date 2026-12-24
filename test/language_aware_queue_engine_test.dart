import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/music_language_service.dart';
import 'package:Miee/features/youtube/domain/song_language_classifier.dart';
import 'package:Miee/shared/models/track.dart';

Track _makeTrack(String id, String title, String artist) {
  return Track(
    id: id,
    title: title,
    artist: artist,
    imageUrl: '',
    duration: '3:30',
  );
}

void main() {
  group('Language-aware scoring weights', () {
    test(
      'verified Tamil discovery outranks unknown-language related track',
      () {
        const relatedBase = 100.0;
        const discoveryBase = 54.0;
        final unknownScore =
            relatedBase + RecommendationService.unknownLanguagePenalty;
        final verifiedTamilScore =
            discoveryBase + RecommendationService.verifiedMatchKnownBonus;
        expect(verifiedTamilScore, greaterThan(unknownScore));
      },
    );

    test(
      'confirmed mismatch penalty overrides any single-strategy base score',
      () {
        const maxBase = 100.0;
        final mismatchScore = maxBase + RecommendationService.mismatchPenalty;
        expect(mismatchScore, lessThan(0));
      },
    );
  });

  group('selectDiverseUpcoming language composition cap', () {
    test('caps unknown-language tracks at maxUnknownTracks (2 of 10)', () {
      final pool =
          <
            ({
              Track track,
              double score,
              String artistNorm,
              String albumNorm,
              String genreNorm,
              String strategy,
            })
          >[];
      final compatMap = <String, LanguageCompatibility>{};

      for (var i = 0; i < 8; i++) {
        final t = _makeTrack('ta_$i', 'Tamil Song $i [Tamil]', 'Artist TA $i');
        pool.add((
          track: t,
          score: 90.0 - i,
          artistNorm: 'artistta$i',
          albumNorm: 'album$i',
          genreNorm: 'melody',
          strategy: 'language_discovery',
        ));
        compatMap[t.id] = LanguageCompatibility.match;
      }

      for (var i = 0; i < 7; i++) {
        final t = _makeTrack('unk_$i', 'Untagged Song $i', 'Artist UNK $i');
        pool.add((
          track: t,
          score: 100.0 - i,
          artistNorm: 'artistunk$i',
          albumNorm: 'unkalbum$i',
          genreNorm: 'pop',
          strategy: 'related_tracks',
        ));
        compatMap[t.id] = LanguageCompatibility.unknown;
      }

      final selected = RecommendationService.selectDiverseUpcoming(
        pool: pool,
        limit: 10,
        maxTracksPerArtist: 2,
        maxUnknownTracks: 2,
        compatibilityByTrackId: compatMap,
      );

      final unknownCount = selected
          .where((t) => compatMap[t.id] == LanguageCompatibility.unknown)
          .length;
      final matchCount = selected
          .where((t) => compatMap[t.id] == LanguageCompatibility.match)
          .length;

      expect(selected.length, 10);
      expect(unknownCount, lessThanOrEqualTo(2));
      expect(matchCount, greaterThanOrEqualTo(8));
    });

    test('returns fewer tracks rather than exceeding maxUnknownTracks', () {
      final pool =
          <
            ({
              Track track,
              double score,
              String artistNorm,
              String albumNorm,
              String genreNorm,
              String strategy,
            })
          >[];
      final compatMap = <String, LanguageCompatibility>{};

      for (var i = 0; i < 3; i++) {
        final t = _makeTrack('ta_$i', 'Tamil Song $i [Tamil]', 'Artist TA $i');
        pool.add((
          track: t,
          score: 90.0,
          artistNorm: 'artistta$i',
          albumNorm: '',
          genreNorm: '',
          strategy: 'same_artist',
        ));
        compatMap[t.id] = LanguageCompatibility.match;
      }
      for (var i = 0; i < 5; i++) {
        final t = _makeTrack('unk_$i', 'Untagged Song $i', 'Artist UNK $i');
        pool.add((
          track: t,
          score: 75.0,
          artistNorm: 'artistunk$i',
          albumNorm: '',
          genreNorm: '',
          strategy: 'related_tracks',
        ));
        compatMap[t.id] = LanguageCompatibility.unknown;
      }

      final selected = RecommendationService.selectDiverseUpcoming(
        pool: pool,
        limit: 10,
        maxTracksPerArtist: 2,
        maxUnknownTracks: 2,
        compatibilityByTrackId: compatMap,
      );

      expect(selected.length, 5);
    });
  });

  group('MusicLanguageService.getLanguageDistribution', () {
    test(
      'returns normalized distribution ignoring short clicks and duplicates',
      () {
        final now = DateTime(2026, 12, 24, 12, 0);
        final history = [
          // Meaningful Tamil plays
          ListeningEvent(
            id: '1',
            trackId: 't1',
            title: 'Song A [Tamil]',
            artist: 'Artist 1',
            source: 'youtube',
          completionRatio: 0.9,
          listenedSec: 180,
            durationSec: 200,
            timestamp: now.subtract(const Duration(hours: 2)),
          ),
          // Duplicate of same track in same minute — must be ignored
          ListeningEvent(
            id: '2',
            trackId: 't1',
            title: 'Song A [Tamil]',
            artist: 'Artist 1',
            source: 'youtube',
          completionRatio: 0.9,
          listenedSec: 180,
            durationSec: 200,
            timestamp: now.subtract(const Duration(hours: 2)),
          ),
          ListeningEvent(
            id: '3',
            trackId: 't2',
            title: 'Song B [Tamil]',
            artist: 'Artist 2',
            source: 'youtube',
          completionRatio: 0.9,
          listenedSec: 200,
            durationSec: 220,
            timestamp: now.subtract(const Duration(days: 1)),
          ),
          // Meaningful Telugu play
          ListeningEvent(
            id: '4',
            trackId: 't3',
            title: 'Song C [Telugu]',
            artist: 'Artist 3',
            source: 'youtube',
          completionRatio: 0.9,
          listenedSec: 180,
            durationSec: 210,
            timestamp: now.subtract(const Duration(days: 1)),
          ),
          // Accidental short click — must be ignored
          ListeningEvent(
            id: '5',
            trackId: 't4',
            title: 'Song D [Hindi]',
            artist: 'Artist 4',
            source: 'youtube',
          completionRatio: 0.9,
          listenedSec: 5,
            durationSec: 200,
            timestamp: now.subtract(const Duration(minutes: 5)),
          ),
        ];

        final dist = MusicLanguageService.getLanguageDistribution(
          history: history,
          now: now,
        );

        expect(dist.containsKey('Tamil'), isTrue);
        expect(dist.containsKey('Telugu'), isTrue);
        expect(dist.containsKey('Hindi'), isFalse);
        expect(dist['Tamil']!, greaterThan(dist['Telugu']!));
        final sum = dist.values.fold<double>(0.0, (a, b) => a + b);
        expect(sum, closeTo(1.0, 0.01));
      },
    );

    test('returns empty map when fewer than minMeaningfulPlays exist', () {
      final now = DateTime(2026, 12, 24, 12, 0);
      final dist = MusicLanguageService.getLanguageDistribution(
        history: [
          ListeningEvent(
            id: '1',
            trackId: 't1',
            title: 'Only One [Tamil]',
            artist: 'Artist 1',
            source: 'youtube',
          completionRatio: 0.9,
          listenedSec: 120,
            durationSec: 200,
            timestamp: now,
          ),
        ],
        now: now,
      );
      expect(dist, isEmpty);
    });
  });
}
