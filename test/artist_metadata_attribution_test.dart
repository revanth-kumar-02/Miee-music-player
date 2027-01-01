import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/youtube/domain/youtube_metadata_cleaner.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:Miee/shared/utils/display_artist_normalizer.dart';

void main() {
  group('Artist Metadata Attribution Accuracy', () {
    test('1. "Lyrics by Vendhan" is never treated as performing artist', () {
      final cleaned = YouTubeMetadataCleaner.clean(
        rawTitle: 'Thaniyaatha Kadhal (Irandu Vaanam)',
        rawChannel: 'Lyrics by Vendhan',
      );
      expect(cleaned.artist, 'Unknown Artist');
      expect(cleaned.rawChannel, 'Lyrics by Vendhan');
      expect(
        DisplayArtistNormalizer.normalize('Lyrics by Vendhan'),
        'Unknown Artist',
      );
    });

    test('2. non-performer credit strings are detected accurately', () {
      expect(
        YouTubeMetadataCleaner.isNonPerformerCredit('Lyrics by Vendhan'),
        isTrue,
      );
      expect(
        YouTubeMetadataCleaner.isNonPerformerCredit('Written by Kabilan'),
        isTrue,
      );
      expect(
        YouTubeMetadataCleaner.isNonPerformerCredit('Composed by Harris'),
        isTrue,
      );
      expect(
        YouTubeMetadataCleaner.isNonPerformerCredit('Produced by Studio X'),
        isTrue,
      );
      expect(
        YouTubeMetadataCleaner.isNonPerformerCredit('Directed by Lokesh'),
        isTrue,
      );
      expect(
        YouTubeMetadataCleaner.isNonPerformerCredit('Uploaded by Fan'),
        isTrue,
      );
      expect(
        YouTubeMetadataCleaner.isNonPerformerCredit('Sid Sriram'),
        isFalse,
      );
      expect(
        YouTubeMetadataCleaner.isNonPerformerCredit('A.R. Rahman'),
        isFalse,
      );
    });

    test(
        '3. YouTubeVideo.toTrack preserves rawChannel while protecting Track.artist',
        () {
      const video = YouTubeVideo(
        id: 'thani000001',
        title: 'Thaniyaatha Kadhal (Irandu Vaanam)',
        channelTitle: 'Lyrics by Vendhan',
        thumbnailUrl: 'https://example.com/thumb.jpg',
        duration: '3:42',
        viewCount: '',
      );
      final track = video.toTrack();
      expect(track.artist, 'Unknown Artist');
      expect(track.displayArtist, 'Unknown Artist');
      expect(track.rawArtist, 'Lyrics by Vendhan');
    });

    test('4 & 5. Official Topic artist metadata is cleanly extracted', () {
      final cleaned = YouTubeMetadataCleaner.clean(
        rawTitle: 'Kalla Nikkiriye',
        rawChannel: 'Sid Sriram - Topic',
      );
      expect(cleaned.artist, 'Sid Sriram');
    });

    test('6. Featured artists and verified reliableArtist are preserved', () {
      final cleaned = YouTubeMetadataCleaner.clean(
        rawTitle: 'Vazhithunaiye',
        rawChannel: 'Lyrics by Vendhan',
        reliableArtist: 'Leon James, Sid Sriram',
      );
      expect(cleaned.artist, 'Leon James, Sid Sriram');
    });

    test(
        '7 & 8. DisplayArtistNormalizer filters persisted attribution credits cleanly',
        () {
      final persisted = const Track(
        id: 'youtube_thani000001',
        title: 'Thaniyaatha Kadhal (Irandu Vaanam)',
        artist: 'Lyrics by Vendhan',
        imageUrl: '',
        duration: '3:42',
        rawArtist: 'Lyrics by Vendhan',
        sourceProvider: 'youtube',
      );
      expect(persisted.displayArtist, 'Unknown Artist');
      expect(persisted.rawArtist, 'Lyrics by Vendhan');

      // Mixed segment keeps verified performer while dropping lyricist credit
      expect(
        DisplayArtistNormalizer.normalize('Sid Sriram · Lyrics by Vendhan'),
        'Sid Sriram',
      );
    });
  });
}
