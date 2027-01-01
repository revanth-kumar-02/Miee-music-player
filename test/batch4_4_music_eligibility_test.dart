import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/recommendations/data/radio_service.dart';
import 'package:Miee/features/recommendations/domain/radio_models.dart';
import 'package:Miee/features/youtube/domain/music_result_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';

void main() {
  group('Batch 4.4 — Music Content Eligibility Filter', () {
    test('rejects utility audio using multi-signal scoring', () {
      final cases = <({String title, String artist, String duration})>[
        (
          title: 'Iphone Ringtone Trap (Remix)',
          artist: 'Jasser Labidi',
          duration: '2:18',
        ),
        (
          title: 'Android Notification Sound',
          artist: 'Mobile Sounds',
          duration: '0:08',
        ),
        (
          title: 'Morning Alarm Tone',
          artist: 'Wake Up Crew',
          duration: '0:32',
        ),
        (
          title: 'UI Sound Effects Pack',
          artist: 'System Audio',
          duration: '0:44',
        ),
        (
          title: 'Incoming Call Ringtone HD',
          artist: 'Top Caller Tunes',
          duration: '0:30',
        ),
        (
          title: 'WhatsApp Message Tone',
          artist: 'Alert Sounds',
          duration: '0:05',
        ),
      ];

      for (final c in cases) {
        final verdict = MusicResultClassifier.evaluateRecommendationEligibility(
          title: c.title,
          artist: c.artist,
          duration: c.duration,
        );
        expect(
          verdict.eligible,
          isFalse,
          reason:
              'Expected utility audio to be rejected: ${c.title} (${c.artist})',
        );
        expect(verdict.utilityScore, greaterThanOrEqualTo(3));
        expect(verdict.reason, isNotNull);
      }
    });

    test('keeps genuine music eligible including ambiguous single words', () {
      final eligibleCases = <({String title, String artist, String duration})>[
        (
          title: 'Ringtone',
          artist: 'Karan Aujla',
          duration: '3:12',
        ),
        (
          title: 'Alarm',
          artist: 'Anne-Marie',
          duration: '3:25',
        ),
        (
          title: 'Ringtone Remix',
          artist: 'DJ Shadow',
          duration: '3:30',
        ),
        (
          title: 'Blinding Lights (Official Remix)',
          artist: 'The Weeknd',
          duration: '3:22',
        ),
        (
          title: 'Aathi Iva Yarraa',
          artist: 'Sushin Shyam & Rajpriyan',
          duration: '3:07',
        ),
        (
          title: 'Interlude',
          artist: 'Indie Artist',
          duration: '0:38',
        ),
        (
          title: 'Peaceful Piano Instrumental',
          artist: 'Studio Keys',
          duration: '2:45',
        ),
        (
          title: 'Unplugged Live Session (Acoustic)',
          artist: 'A. R. Rahman',
          duration: '4:10',
        ),
      ];

      for (final c in eligibleCases) {
        final verdict = MusicResultClassifier.evaluateRecommendationEligibility(
          title: c.title,
          artist: c.artist,
          duration: c.duration,
        );
        expect(
          verdict.eligible,
          isTrue,
          reason:
              'Expected genuine music to stay eligible: ${c.title} (${c.artist})',
        );
      }
    });

    test('YouTube classifier rejects ringtone uploads via shared eligibility',
        () {
      const ringtoneVideo = YouTubeVideo(
        id: 'rt123456789',
        title: 'Iphone Ringtone Trap (Remix)',
        channelTitle: 'Jasser Labidi',
        thumbnailUrl: '',
        duration: '2:18',
        viewCount: '1M',
      );
      final classification = MusicResultClassifier.classify(
        ringtoneVideo,
        enableLogging: false,
      );
      expect(classification.isMusic, isFalse);
      expect(classification.confidence, MusicTrackConfidence.rejected);
      expect(classification.rejectionReason, 'utility_audio_ringtone');
    });

    test('RadioService filters utility audio from non-YouTube candidates',
        () async {
      final radioService = RadioService();
      const seed = Track(
        id: 'seed_1',
        title: 'Ashke',
        artist: 'Karan Aujla & MXRCI',
        imageUrl: '',
        duration: '3:15',
      );
      final pool = <Track>[
        const Track(
          id: 'itunes_rt',
          title: 'Iphone Ringtone Trap (Remix)',
          artist: 'Jasser Labidi',
          imageUrl: '',
          duration: '2:18',
        ),
        const Track(
          id: 'itunes_alarm',
          title: 'Morning Alarm Tone',
          artist: 'Alarm Sounds',
          imageUrl: '',
          duration: '0:35',
        ),
        const Track(
          id: 'itunes_valid',
          title: 'Softly',
          artist: 'Karan Aujla',
          imageUrl: '',
          duration: '2:51',
        ),
      ];

      final result = await radioService.generateSongRadio(
        seedTrack: seed,
        signals: const RadioContextSignals(),
        limit: 5,
        candidatePoolOverride: pool,
      );

      expect(result.tracks.length, 1);
      expect(result.tracks.first.title, 'Softly');
    });

    test(
        'RecommendationService preserves utility-audio rejection in classifier',
        () {
      const utilityTrack = Track(
        id: 'non_yt_1',
        title: 'Samsung Notification Sound',
        artist: 'System Sounds',
        imageUrl: '',
        duration: '0:12',
      );
      final verdict = MusicResultClassifier.evaluateRecommendationEligibility(
        title: utilityTrack.title,
        artist: utilityTrack.artist,
        duration: utilityTrack.duration,
      );
      expect(verdict.eligible, isFalse);
      expect(verdict.reason, 'utility_audio_notification');
    });
  });
}
