import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/youtube/domain/music_result_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

void main() {
  group('MusicResultClassifier generic placeholder & quality filtering', () {
    test('rejects generic placeholder spam uploads lacking recording identity',
        () {
      const spamTitles = [
        'New song 2026',
        'Latest song 2026',
        'Trending music',
        'Top hits 2026',
      ];
      for (final title in spamTitles) {
        const channel = 'Random Uploads HD';
        final video = YouTubeVideo(
          id: 'spam0000001',
          title: title,
          channelTitle: channel,
          thumbnailUrl: '',
          duration: '3:12',
          viewCount: '1200',
        );
        expect(
          MusicResultClassifier.isValidMusicTrack(video),
          isFalse,
          reason: 'Expected generic spam "$title" to be rejected',
        );
      }
    });

    test(
        'preserves legitimate independent artists and tracks with words like new/top/trending',
        () {
      const indieTrack = YouTubeVideo(
        id: 'indie000001',
        title: 'New York Nagaram',
        channelTitle: 'Independent Covers',
        thumbnailUrl: '',
        duration: '4:15',
        viewCount: '85000',
      );
      expect(MusicResultClassifier.isValidMusicTrack(indieTrack), isTrue);

      const verifiedTopic = YouTubeVideo(
        id: 'topic000001',
        title: 'Trending',
        channelTitle: 'Muyeez - Topic',
        thumbnailUrl: '',
        duration: '2:34',
        viewCount: '450000',
      );
      expect(MusicResultClassifier.isValidMusicTrack(verifiedTopic), isTrue);
    });

    test('rejects long episodic PART N interview/podcast clips', () {
      const interview = YouTubeVideo(
        id: 'pod00000001',
        title: 'feat. Hanumankind: PART 1',
        channelTitle: 'Yung Raja',
        thumbnailUrl: '',
        duration: '10:26',
        viewCount: '25000',
      );
      expect(MusicResultClassifier.isValidMusicTrack(interview), isFalse);
    });

    test('rejects sports auction and discussion clips while keeping anthems', () {
      const discussion = YouTubeVideo(
        id: 'ipl00000001',
        title: 'IPL 2027 CSK auction discussion',
        channelTitle: 'Syed WTF',
        thumbnailUrl: '',
        duration: '12:40',
        viewCount: '45000',
      );
      expect(MusicResultClassifier.isValidIndividualSong(discussion), isFalse);

      const anthem = YouTubeVideo(
        id: 'ipl00000002',
        title: 'CSK Official Anthem Song',
        channelTitle: 'Chennai Super Kings',
        thumbnailUrl: '',
        duration: '3:15',
        viewCount: '1200000',
      );
      expect(MusicResultClassifier.isValidIndividualSong(anthem), isTrue);
    });

    test('preserves motion poster rap/theme tracks while rejecting plain promo motion posters',
        () {
      const motionPosterTheme = YouTubeVideo(
        id: 'NpRI7Ag9gbE',
        title: 'Motion Poster Rap - Undercover Unit Theme',
        channelTitle: 'Sai Abhyankkar',
        thumbnailUrl: '',
        duration: '1:05',
        viewCount: '500000',
      );
      expect(
        MusicResultClassifier.isValidIndividualSong(motionPosterTheme),
        isTrue,
      );

      const plainMotionPoster = YouTubeVideo(
        id: 'mpPromo0001',
        title: 'Movie Official Motion Poster',
        channelTitle: 'Random Film Hub',
        thumbnailUrl: '',
        duration: '0:45',
        viewCount: '12000',
      );
      expect(
        MusicResultClassifier.isValidIndividualSong(plainMotionPoster),
        isFalse,
      );
    });
  });
}
