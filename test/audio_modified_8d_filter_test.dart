import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/search/domain/search_deduplicator.dart';
import 'package:Miee/features/youtube/domain/music_result_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

YouTubeVideo _video({
  required String id,
  required String title,
  required String channel,
  String duration = '3:45',
}) {
  return YouTubeVideo(
    id: id,
    title: title,
    channelTitle: channel,
    thumbnailUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    duration: duration,
    viewCount: '0',
    canonicalArtist: channel,
  );
}

void main() {
  group('Unofficial 8D/16D/3D edit filtering', () {
    test('MusicResultClassifier rejects unofficial "8D SONG" upload', () {
      final fake = _video(
        id: 'GxlnWUPWRIs',
        title: 'O.M - FA FA FA 8D SONG',
        channel: 'BEATVERSEMAHI',
        duration: '5:24',
      );
      final verdict = MusicResultClassifier.classify(fake);
      expect(verdict.isMusic, isFalse);
      expect(verdict.confidence, MusicTrackConfidence.rejected);
    });

    test('MusicResultClassifier keeps real original song untouched', () {
      final original = _video(
        id: 'orig_id_1',
        title: 'O.M - FA FA FA (Official Audio)',
        channel: 'Think Music India',
        duration: '3:30',
      );
      final verdict = MusicResultClassifier.classify(original);
      expect(verdict.isMusic, isTrue);
    });

    test('SearchDeduplicator blocks "8D SONG" and "16D Audio Version" uploads', () {
      final intent = QueryIntent.fromQuery('FA FA FA');
      expect(
        SearchDeduplicator.detectEditType(
          _video(
            id: 'fake1',
            title: 'O.M - FA FA FA 8D SONG',
            channel: 'BEATVERSEMAHI',
          ),
          intent,
        ),
        anyOf(EditType.audioModified, EditType.nonMusicEntertainment),
      );
      expect(
        SearchDeduplicator.detectEditType(
          _video(
            id: 'fake2',
            title: 'Hit Song 16D Audio Version',
            channel: 'RandomChannel',
          ),
          intent,
        ),
        anyOf(EditType.audioModified, EditType.nonMusicEntertainment),
      );
      expect(
        SearchDeduplicator.detectEditType(
          _video(
            id: 'real1',
            title: 'O.M - FA FA FA',
            channel: 'Think Music India',
          ),
          intent,
        ),
        EditType.none,
      );
    });
  });
}
