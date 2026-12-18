import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/search/domain/canonical_music_ranker.dart';
import 'package:Miee/features/search/domain/search_deduplicator.dart';
import 'package:Miee/features/youtube/domain/recording_version_info.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

YouTubeVideo _video({
  required String id,
  required String title,
  String channelTitle = 'Official Channel',
  String? canonicalTitle,
  String? canonicalArtist,
  String? albumName,
  String duration = '3:30',
  String viewCount = '100K views',
  int? rawViewCount = 100000,
  RecordingVersionInfo? versionInfo,
}) {
  return YouTubeVideo(
    id: id,
    title: title,
    channelTitle: channelTitle,
    thumbnailUrl: '',
    duration: duration,
    viewCount: viewCount,
    rawViewCount: rawViewCount,
    canonicalTitle: canonicalTitle,
    canonicalArtist: canonicalArtist,
    albumName: albumName,
    versionInfo: versionInfo,
  );
}

void main() {
  group('Unicode Canonical Deduplication (CanonicalMusicRanker.rankVideos)',
      () {
    test('1. Two different Tamil songs both survive', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'ta_1',
            title: 'முன்பே வா',
            channelTitle: 'ஏ. ஆர். ரஹ்மான்',
          ),
          _video(
            id: 'ta_2',
            title: 'கண்ணதாசன் பாடல்',
            channelTitle: 'அனிருத் ரவிச்சந்தர்',
          ),
        ],
        query: 'tamil song',
      );
      expect(results.map((v) => v.id), containsAll(['ta_1', 'ta_2']));
      expect(results.length, 2);
    });

    test('2. Two different Hindi songs both survive', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'hi_1',
            title: 'तुम ही हो',
            channelTitle: 'अरिजीत सिंह',
          ),
          _video(
            id: 'hi_2',
            title: 'केसरिया',
            channelTitle: 'प्रीतम',
          ),
        ],
        query: 'hindi song',
      );
      expect(results.map((v) => v.id), containsAll(['hi_1', 'hi_2']));
      expect(results.length, 2);
    });

    test('3. Two different Japanese songs both survive', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'ja_1',
            title: '夜に駆ける',
            channelTitle: 'YOASOBI',
          ),
          _video(
            id: 'ja_2',
            title: '紅蓮華',
            channelTitle: 'LiSA',
          ),
        ],
        query: 'japanese song',
      );
      expect(results.map((v) => v.id), containsAll(['ja_1', 'ja_2']));
      expect(results.length, 2);
    });

    test('4. Two different Korean songs both survive', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'ko_1',
            title: '봄날',
            channelTitle: '방탄소년단',
          ),
          _video(
            id: 'ko_2',
            title: '강남스타일',
            channelTitle: '싸이',
          ),
        ],
        query: 'korean song',
      );
      expect(results.map((v) => v.id), containsAll(['ko_1', 'ko_2']));
      expect(results.length, 2);
    });

    test('5. Same canonical Tamil song is still deduplicated', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'ta_dup_1',
            title: 'முன்பே வா!',
            canonicalTitle: 'முன்பே வா',
            canonicalArtist: 'ஏ. ஆர். ரஹ்மான்',
            rawViewCount: 500000,
          ),
          _video(
            id: 'ta_dup_2',
            title: 'முன்பே வா',
            canonicalTitle: 'முன்பே வா',
            canonicalArtist: 'ஏ ஆர் ரஹ்மான்',
            rawViewCount: 50000,
          ),
        ],
        query: 'முன்பே வா',
      );
      expect(results.length, 1);
      expect(results.first.id, 'ta_dup_1');
    });

    test('6. Same canonical Hindi song is still deduplicated', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'hi_dup_1',
            title: 'तुम ही हो',
            canonicalTitle: 'तुम ही हो',
            canonicalArtist: 'अरिजीत सिंह',
            rawViewCount: 900000,
          ),
          _video(
            id: 'hi_dup_2',
            title: 'तुम ही हो -',
            canonicalTitle: 'तुम ही हो',
            canonicalArtist: 'अरिजीत सिंह',
            rawViewCount: 90000,
          ),
        ],
        query: 'तुम ही हो',
      );
      expect(results.length, 1);
      expect(results.first.id, 'hi_dup_1');
    });

    test('7. Different songs by the same artist remain separate', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'ta_same_art_1',
            title: 'முன்பே வா',
            canonicalArtist: 'ஏ. ஆர். ரஹ்மான்',
          ),
          _video(
            id: 'ta_same_art_2',
            title: 'மன்னிப்பாயா',
            canonicalArtist: 'ஏ. ஆர். ரஹ்மான்',
          ),
        ],
        query: 'ஏ. ஆர். ரஹ்மான்',
      );
      expect(results.length, 2);
    });

    test('8. Similar titles by different artists remain separate', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'sim_1',
            title: 'காதல்',
            canonicalArtist: 'அனிருத்',
          ),
          _video(
            id: 'sim_2',
            title: 'காதல்',
            canonicalArtist: 'யுவன் சங்கர் ராஜா',
          ),
        ],
        query: 'காதல்',
      );
      expect(results.length, 2);
    });

    test(
        '9. Missing artist metadata does not cause unrelated songs to collapse',
        () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'no_art_1',
            title: 'காதல்',
            channelTitle: '',
            canonicalArtist: '',
          ),
          _video(
            id: 'no_art_2',
            title: 'காதல்',
            channelTitle: '',
            canonicalArtist: null,
          ),
        ],
        query: 'காதல்',
      );
      expect(results.length, 2);
    });

    test('10. Missing title metadata does not create a shared collision key',
        () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'no_title_1',
            title: '',
            canonicalTitle: '',
            channelTitle: 'Artist A',
          ),
          _video(
            id: 'no_title_2',
            title: '...',
            canonicalTitle: null,
            channelTitle: 'Artist A',
          ),
        ],
        query: 'Artist A',
      );
      expect(results.length, 2);
    });

    test('11. Existing English duplicate detection still works', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'mb_111',
            title: 'Shape of You',
            canonicalTitle: 'Shape of You',
            canonicalArtist: 'Ed Sheeran',
            rawViewCount: 1000000,
          ),
          _video(
            id: 'itunes_222',
            title: 'Shape of You!',
            canonicalTitle: 'Shape of You',
            canonicalArtist: 'Ed Sheeran',
            rawViewCount: 100000,
          ),
        ],
        query: 'Shape of You',
      );
      expect(results.length, 1);
      expect(results.first.id, 'mb_111');
    });

    test('12. Existing version/arrangement distinctions remain intact', () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'ver_studio',
            title: 'Starlight',
            canonicalTitle: 'Starlight',
            canonicalArtist: 'Muse',
            versionInfo: const RecordingVersionInfo(
              versionType: RecordingVersionType.original,
            ),
          ),
          _video(
            id: 'ver_live',
            title: 'Starlight (Live)',
            canonicalTitle: 'Starlight',
            canonicalArtist: 'Muse',
            versionInfo: const RecordingVersionInfo(
              versionType: RecordingVersionType.live,
              versionLabel: 'Live',
            ),
          ),
        ],
        query: 'Starlight Muse',
      );
      expect(results.length, 2);
    });
  });

  group(
      'Empty-Artist Tribute & Cover Filtering (CanonicalMusicRanker.isTributeOrCover)',
      () {
    test('13. Empty canonicalArtist does not bypass cover checks', () {
      final intent = QueryIntent.fromQuery('Blinding Lights');
      final cover = _video(
        id: 'cov_1',
        title: 'Blinding Lights (Cover)',
        channelTitle: 'Random Uploader',
        canonicalArtist: '',
      );
      expect(
          CanonicalMusicRanker.isTributeOrCover(cover, intent: intent), isTrue);
    });

    test('14. Empty channelTitle does not bypass cover checks', () {
      final intent = QueryIntent.fromQuery('Blinding Lights');
      final cover = _video(
        id: 'cov_2',
        title: 'Blinding Lights (Piano Cover)',
        channelTitle: '',
        canonicalArtist: null,
      );
      expect(
          CanonicalMusicRanker.isTributeOrCover(cover, intent: intent), isTrue);
    });

    test(
        '15. Missing both artist fields does not automatically classify a track as a cover',
        () {
      final intent = QueryIntent.fromQuery('Blinding Lights');
      final normal = _video(
        id: 'norm_1',
        title: 'Blinding Lights',
        channelTitle: '',
        canonicalArtist: '',
      );
      expect(CanonicalMusicRanker.isTributeOrCover(normal, intent: intent),
          isFalse);
    });

    test('16. Explicit tribute uploads are still detected when evidence exists',
        () {
      final intent = QueryIntent.fromQuery('Shape of You');
      final tribute = _video(
        id: 'trib_1',
        title: 'Shape of You',
        channelTitle: 'Vitamin String Quartet',
        albumName: 'Vitamin String Quartet Performs Ed Sheeran',
      );
      expect(CanonicalMusicRanker.isTributeOrCover(tribute, intent: intent),
          isTrue);
    });

    test('17. Explicit cover uploads are still detected when evidence exists',
        () {
      final intent = QueryIntent.fromQuery('Shape of You');
      final cover = _video(
        id: 'cov_3',
        title: 'Shape of You [Cover]',
        channelTitle: 'Acoustic Sessions',
      );
      expect(
          CanonicalMusicRanker.isTributeOrCover(cover, intent: intent), isTrue);
    });

    test('18. Legitimate official artist results remain unaffected', () {
      final intent = QueryIntent.fromQuery('Shape of You');
      final official = _video(
        id: 'off_1',
        title: 'Shape of You',
        channelTitle: 'Ed Sheeran',
        canonicalArtist: 'Ed Sheeran',
        albumName: '÷ (Deluxe)',
      );
      expect(CanonicalMusicRanker.isTributeOrCover(official, intent: intent),
          isFalse);
    });

    test('19. Existing query-intent exceptions continue working', () {
      final coverIntent = QueryIntent.fromQuery('Shape of You cover');
      final artistIntent =
          QueryIntent.fromQuery('Vitamin String Quartet Shape of You');
      final cover = _video(
        id: 'cov_4',
        title: 'Shape of You (Cover)',
        channelTitle: 'Vitamin String Quartet',
      );
      expect(CanonicalMusicRanker.isTributeOrCover(cover, intent: coverIntent),
          isFalse);
      expect(CanonicalMusicRanker.isTributeOrCover(cover, intent: artistIntent),
          isFalse);
    });
  });

  group(
      'Mixed English & Regional Integration (CanonicalMusicRanker.rankVideos)',
      () {
    test('20. Stable results for mixed English and regional-language input',
        () {
      final results = CanonicalMusicRanker.rankVideos(
        [
          _video(
            id: 'mix_en',
            title: 'Why This Kolaveri Di',
            canonicalArtist: 'Dhanush',
          ),
          _video(
            id: 'mix_ta',
            title: 'முன்பே வா',
            canonicalArtist: 'ஏ. ஆர். ரஹ்மான்',
          ),
          _video(
            id: 'mix_hi',
            title: 'तुम ही हो',
            canonicalArtist: 'अरिजीत सिंह',
          ),
          _video(
            id: 'mix_ta_dup',
            title: 'முன்பே வா!',
            canonicalArtist: 'ஏ. ஆர். ரஹ்மான்',
          ),
        ],
        query: 'indian hits',
      );
      expect(results.map((v) => v.id),
          containsAll(['mix_en', 'mix_ta', 'mix_hi']));
      expect(results.length, 3);
    });
  });
}
