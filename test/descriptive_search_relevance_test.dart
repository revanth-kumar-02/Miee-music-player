import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/search/domain/query_relevance_evaluator.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

void main() {
  group('QueryRelevanceEvaluator.isDescriptiveMusicQuery', () {
    test('detects descriptive chart, mood, genre, and language queries', () {
      const descriptiveQueries = [
        'Trending Hit Songs',
        'Latest Hit Songs',
        'Acoustic Unplugged Songs',
        'Chill Lofi Beats',
        'Tamil Melody Songs',
        'Malayalam Romantic Songs',
        'Telugu Dance Hits',
        'Hindi Party Songs',
        'International Pop Hits',
      ];
      for (final q in descriptiveQueries) {
        expect(
          QueryRelevanceEvaluator.isDescriptiveMusicQuery(q),
          isTrue,
          reason: 'Expected "$q" to be classified as descriptive',
        );
      }
    });

    test(
        'does not classify exact titles, artists, or movie soundtracks as descriptive',
        () {
      const nonDescriptiveQueries = [
        'Aathiram',
        'Aeroplane',
        "Killin' 'em",
        'Scene movie songs',
        'Anirudh hits',
        'A. R. Rahman songs',
        'Vikram soundtrack',
        'chill',
      ];
      for (final q in nonDescriptiveQueries) {
        expect(
          QueryRelevanceEvaluator.isDescriptiveMusicQuery(q),
          isFalse,
          reason: 'Expected "$q" NOT to be classified as descriptive',
        );
      }
    });
  });

  group(
      'QueryRelevanceEvaluator.isCandidateRelevant for descriptive vs exact queries',
      () {
    test(
        'accepts valid lofi/acoustic tracks for descriptive queries without literal title match',
        () {
      const lofiTrack = YouTubeVideo(
        id: 'lofi0000001',
        title: 'Midnight Rain Study Session',
        channelTitle: 'Lofi Girl',
        thumbnailUrl: '',
        duration: '2:45',
        viewCount: '100000',
      );
      expect(
        QueryRelevanceEvaluator.isCandidateRelevant(
          lofiTrack,
          query: 'Chill Lofi Beats',
        ),
        isTrue,
      );
    });

    test('preserves strict token matching for exact-title queries', () {
      const unrelated = YouTubeVideo(
        id: 'unrel000001',
        title: 'Completely Different Song',
        channelTitle: 'Random Artist',
        thumbnailUrl: '',
        duration: '3:10',
        viewCount: '5000',
      );
      expect(
        QueryRelevanceEvaluator.isCandidateRelevant(
          unrelated,
          query: 'Aathiram',
        ),
        isFalse,
      );
    });
  });
}
