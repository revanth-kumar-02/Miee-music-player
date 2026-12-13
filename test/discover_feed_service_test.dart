import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/discover_category.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';

void main() {
  group('DiscoverCategory & buildDiscoverQueries personalization', () {
    test(
        'Tamil + Malayalam profile builds regional queries and never hardcodes defaults',
        () {
      const req = DiscoverFeedRequest(
        category: DiscoverCategory.charts,
        preferredLanguages: ['Tamil', 'Malayalam'],
        favouriteArtistNames: ['Anirudh Ravichander', 'Sushin Shyam'],
      );
      final queries = RecommendationService.buildDiscoverQueries(req);
      expect(queries.any((q) => q.toLowerCase().contains('tamil')), isTrue);
      expect(queries.any((q) => q.toLowerCase().contains('malayalam')), isTrue);
      expect(queries.length, lessThanOrEqualTo(3));
    });

    test('Empty / guest profile uses non-hardcoded global queries', () {
      const req = DiscoverFeedRequest(
        category: DiscoverCategory.charts,
        preferredLanguages: [],
        favouriteArtistNames: [],
      );
      final queries = RecommendationService.buildDiscoverQueries(req);
      expect(queries, isNotEmpty);
      expect(queries.any((q) => q.toLowerCase().contains('tamil')), isFalse);
    });

    test(
        'Moods category incorporates selected subcategory and preferred language',
        () {
      const req = DiscoverFeedRequest(
        category: DiscoverCategory.moods,
        subcategory: 'Romantic',
        preferredLanguages: ['Tamil'],
      );
      final queries = RecommendationService.buildDiscoverQueries(req);
      expect(queries.first.toLowerCase(), contains('tamil'));
      expect(queries.first.toLowerCase(), contains('romantic'));
    });
  });

  group('RecommendationService.scoreDiscoverCandidate', () {
    test(
        'boosts preferred language and favourite artist while penalizing wrong language',
        () {
      const req = DiscoverFeedRequest(
        category: DiscoverCategory.newReleases,
        preferredLanguages: ['Tamil'],
        favouriteArtistNames: ['Anirudh Ravichander'],
      );
      const tamilFav = Track(
        id: 'youtube_tam00000001',
        title: 'Pathikichu (Tamil)',
        artist: 'Anirudh Ravichander',
        duration: '3:20',
        imageUrl: 'https://example.com/art.jpg',
        filePath: '',
        albumName: 'Vidaamuyarchi',
      );
      const hindiOther = Track(
        id: 'youtube_hin00000001',
        title: 'Some Hindi Song (Hindi)',
        artist: 'Other Artist',
        duration: '3:10',
        imageUrl: '',
        filePath: '',
      );

      final tamilScore = RecommendationService.scoreDiscoverCandidate(
        tamilFav,
        request: req,
      );
      final hindiScore = RecommendationService.scoreDiscoverCandidate(
        hindiOther,
        request: req,
      );
      expect(tamilScore, greaterThan(90.0));
      expect(hindiScore, lessThan(35.0));
    });
  });

  group(
      'RecommendationService.getDiscoverFeed caching, spam filtering & pagination',
      () {
    test(
        'filters spam, deduplicates, paginates page 1->2, and serves cache on repeat',
        () async {
      final ytRepo = YouTubeRepository(
        explodeSearchOverride: (String query, {int page = 1}) async {
          if (page == 1) {
            return [
              const YouTubeVideo(
                id: 'spam0000001',
                title: 'New song 2026',
                channelTitle: 'Random Uploads',
                thumbnailUrl: '',
                duration: '3:00',
                viewCount: '100',
              ),
              for (int i = 0; i < 6; i++)
                YouTubeVideo(
                  id: 'v1${i}_${query.hashCode.abs()}'
                      .padRight(11, '0')
                      .substring(0, 11),
                  title: 'Tamil Track $i (Tamil)',
                  channelTitle: 'Artist $i',
                  thumbnailUrl: '',
                  duration: '3:15',
                  viewCount: '50000',
                ),
            ];
          }
          return [
            for (int i = 0; i < 8; i++)
              YouTubeVideo(
                id: 'v2${i}_${query.hashCode.abs()}'
                    .padRight(11, '0')
                    .substring(0, 11),
                title: 'Tamil Page2 Track $i (Tamil)',
                channelTitle: 'ArtistP2 $i',
                thumbnailUrl: '',
                duration: '3:25',
                viewCount: '40000',
              ),
          ];
        },
      );

      final service = RecommendationService(youtubeRepo: ytRepo);
      const req = DiscoverFeedRequest(
        category: DiscoverCategory.newReleases,
        preferredLanguages: ['Tamil'],
        favouriteArtistNames: ['Anirudh Ravichander'],
      );

      final first = await service.getDiscoverFeed(req);
      expect(first.fromCache, isFalse);
      expect(first.tracks.any((t) => t.title == 'New song 2026'), isFalse);
      expect(first.tracks.length, greaterThanOrEqualTo(10));

      final cached = await service.getDiscoverFeed(req);
      expect(cached.fromCache, isTrue);
      expect(cached.tracks.length, equals(first.tracks.length));

      service.invalidateDiscoverCache();
      final afterInvalidate = await service.getDiscoverFeed(req);
      expect(afterInvalidate.fromCache, isFalse);
    });
  });
}
