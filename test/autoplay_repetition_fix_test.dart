import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/shared/models/track.dart';

Track _track({
  required String id,
  String? sourceId,
  required String title,
  required String artist,
}) {
  return Track(
    id: id,
    sourceId: sourceId,
    title: title,
    artist: artist,
    imageUrl: '',
    duration: '3:40',
  );
}

void main() {
  group('Cross-provider canonical ID extraction', () {
    test('extractAllTrackIds matches iTunes track with YouTube sourceId', () {
      final itunesTrack = _track(
        id: 'itunes_12345',
        sourceId: 'dQw4w9WgXcQ',
        title: 'Example Song',
        artist: 'Example Artist',
      );
      final youtubeTrack = _track(
        id: 'youtube_dQw4w9WgXcQ',
        title: 'Example Song (Official Video)',
        artist: 'Example Artist',
      );

      final itunesIds = RecommendationService.extractAllTrackIds(itunesTrack);
      final youtubeIds = RecommendationService.extractAllTrackIds(youtubeTrack);

      expect(itunesIds, containsAll(['itunes_12345', 'dQw4w9WgXcQ']));
      expect(youtubeIds, equals({'dQw4w9WgXcQ'}));
      expect(itunesIds.intersection(youtubeIds), isNotEmpty);
    });
  });

  group('RecommendationService recent-recommendation window', () {
    test('clearRecentRecommendations resets internal tracking cleanly', () {
      final service = RecommendationService();
      expect(() => service.clearRecentRecommendations(), returnsNormally);
    });
  });

  group('Queue selection uniqueness and caps', () {
    test('returns fewer tracks rather than duplicating when pool is small', () {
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
          >[
            for (var i = 0; i < 6; i++)
              (
                track: _track(
                  id: 'yt_$i',
                  title: 'Unique Song $i',
                  artist: 'Artist $i',
                ),
                score: 100.0 - i,
                artistNorm: 'artist$i',
                albumNorm: 'album$i',
                genreNorm: 'melody',
                strategy: 'related_tracks',
              ),
          ];

      final selected = RecommendationService.selectDiverseUpcoming(
        pool: pool,
        limit: 10,
        maxTracksPerArtist: 2,
      );

      expect(selected.length, 6);
      expect(selected.map((t) => t.id).toSet().length, 6);
    });
  });
}
