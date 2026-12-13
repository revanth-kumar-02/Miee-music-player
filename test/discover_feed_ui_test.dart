import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/discover_category.dart';
import 'package:Miee/features/recommendations/presentation/discover_feed_page.dart';
import 'package:Miee/features/recommendations/providers/discover_providers.dart';
import 'package:Miee/features/recommendations/providers/recommendation_providers.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

void main() {
  late Directory tempHiveDir;

  setUpAll(() async {
    tempHiveDir = await Directory.systemTemp.createTemp('miee_discover_ui_');
    Hive.init(tempHiveDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.profile);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
  });

  tearDownAll(() async {
    try {
      await Hive.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
  });

  group('DiscoverFeedNotifier & DiscoverFeedPage', () {
    test(
        'handles initial load, pagination, subcategory switch, and error/retry',
        () async {
      bool shouldFail = true;
      final ytRepo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (String query, {int page = 1}) async {
          if (shouldFail) {
            throw Exception('Simulated network error');
          }
          return [
            for (int i = 0; i < 5; i++)
              YouTubeVideo(
                id: 'ui_${page}_${i}_${query.hashCode.abs()}'
                    .padRight(11, '0')
                    .substring(0, 11),
                title: 'Tamil Hit $page-$i (Tamil)',
                channelTitle: 'Anirudh Ravichander',
                thumbnailUrl: '',
                duration: '3:15',
                viewCount: '100000',
              ),
          ];
        },
      );

      final service = RecommendationService(youtubeRepo: ytRepo);
      final notifier = DiscoverFeedNotifier(
        service: service,
        category: DiscoverCategory.moods,
        preferredLanguages: const ['Tamil'],
        favouriteArtists: const ['Anirudh Ravichander'],
      );

      await notifier.loadInitial();
      expect(notifier.state.isLoading, isFalse);

      shouldFail = false;
      await notifier.retry();
      expect(notifier.state.isLoading, isFalse);
      expect(notifier.state.tracks, isNotEmpty);

      final countBeforeLoadMore = notifier.state.tracks.length;
      await notifier.loadMore();
      expect(notifier.state.tracks.length,
          greaterThanOrEqualTo(countBeforeLoadMore));

      await notifier.selectSubcategory('Romantic');
      expect(notifier.state.selectedSubcategory, equals('Romantic'));
      expect(notifier.state.isLoading, isFalse);
    });

    testWidgets(
        'DiscoverFeedPage renders category title, subcategory chips, and empty state',
        (tester) async {
      final ytRepo = YouTubeRepository(
        explodeSearchOverride: (String query, {int page = 1}) async => const [],
      );
      final service = RecommendationService(youtubeRepo: ytRepo);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recommendationServiceProvider.overrideWithValue(service),
            currentUserProfileProvider.overrideWithValue(null),
          ],
          child: const MaterialApp(
            home: DiscoverFeedPage(category: DiscoverCategory.moods),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Chill & Moods'), findsOneWidget);
      expect(find.text('Chill'), findsOneWidget);
      expect(find.text('Romantic'), findsOneWidget);
      expect(find.text('No matching tracks found right now.'), findsOneWidget);
    });
  });
}
