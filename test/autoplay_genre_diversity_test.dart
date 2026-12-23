import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/youtube/domain/music_result_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:flutter_test/flutter_test.dart';

YouTubeVideo _video(
  String id,
  String title, {
  String channel = 'Sony Music South',
  String duration = '3:45',
}) {
  return YouTubeVideo(
    id: id,
    title: title,
    channelTitle: channel,
    thumbnailUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    duration: duration,
    viewCount: '1M views',
    rawTitle: title,
    rawChannelTitle: channel,
  );
}

void main() {
  group('MusicResultClassifier.autoplayRejectionReason', () {
    test(
        'returns structured reasons for missing duration, compilation, devotional, and low trust',
        () {
      expect(
        MusicResultClassifier.autoplayRejectionReason(
          _video('v1111111111', 'Test Song (Official Audio)', duration: ''),
        ),
        'missing_duration',
      );
      expect(
        MusicResultClassifier.autoplayRejectionReason(
          _video('v2222222222', 'Anirudh Hit Songs Jukebox Nonstop Mix',
              duration: '44:24'),
        ),
        'compilation_or_mix',
      );
      expect(
        MusicResultClassifier.autoplayRejectionReason(
          _video('v3333333333', 'Siva Tandava Stotram Devotional Song'),
          seedIsDevotional: false,
        ),
        'devotional_drift',
      );
      // Allowed when seed itself is devotional.
      expect(
        MusicResultClassifier.autoplayRejectionReason(
          _video('v4444444444', 'Siva Tandava Stotram (Official Audio)'),
          seedIsDevotional: true,
        ),
        isNull,
      );
      expect(
        MusicResultClassifier.autoplayRejectionReason(
          _video(
            'v5555555555',
            'AI Generated Tamil Hit Song (Official Audio)',
            channel: 'AI Music Beats',
          ),
        ),
        'low_trust_channel',
      );
    });

    test('accepts officialMusic releases with valid duration', () {
      final official = _video(
        'v6666666666',
        'Monica (Official Audio) (From "Coolie") [Tamil]',
        channel: 'Sun Music',
        duration: '3:32',
      );
      expect(MusicResultClassifier.autoplayRejectionReason(official), isNull);
      expect(MusicResultClassifier.isValidAutoplayTrack(official), isTrue);
    });
  });

  group('RecommendationService.relatedGenresFor', () {
    test(
        'maps known genres to related genres without inventing genres when empty',
        () {
      expect(
        RecommendationService.relatedGenresFor('Film Score'),
        containsAll(['melody', 'indie']),
      );
      expect(
        RecommendationService.relatedGenresFor('Indie'),
        containsAll(['melody', 'acoustic']),
      );
      expect(RecommendationService.relatedGenresFor(''), isEmpty);
    });
  });

  group('RecommendationService.selectDiverseUpcoming', () {
    test(
        'spaces distinct artists, albums, and genres instead of clustering same metadata',
        () {
      const a1 = Track(
        id: 'youtube_a1111111111',
        title: 'Song A1',
        artist: 'Artist A',
        albumName: 'Album X',
        genre: 'Melody',
        imageUrl: '',
        duration: '3:30',
      );
      const a2 = Track(
        id: 'youtube_a2222222222',
        title: 'Song A2',
        artist: 'Artist A',
        albumName: 'Album X',
        genre: 'Melody',
        imageUrl: '',
        duration: '3:40',
      );
      const a3 = Track(
        id: 'youtube_a3333333333',
        title: 'Song A3',
        artist: 'Artist A',
        albumName: 'Album Y',
        genre: 'Melody',
        imageUrl: '',
        duration: '3:50',
      );
      const b1 = Track(
        id: 'youtube_b1111111111',
        title: 'Song B1',
        artist: 'Artist B',
        albumName: 'Album Z',
        genre: 'Indie',
        imageUrl: '',
        duration: '3:25',
      );
      const c1 = Track(
        id: 'youtube_c1111111111',
        title: 'Song C1',
        artist: 'Artist C',
        albumName: 'Album W',
        genre: 'Acoustic',
        imageUrl: '',
        duration: '3:15',
      );

      final pool = [
        (
          track: a1,
          score: 100.0,
          artistNorm: 'artist a',
          albumNorm: 'album x',
          genreNorm: 'melody',
          strategy: 'same_artist'
        ),
        (
          track: a2,
          score: 98.0,
          artistNorm: 'artist a',
          albumNorm: 'album x',
          genreNorm: 'melody',
          strategy: 'same_artist'
        ),
        (
          track: a3,
          score: 96.0,
          artistNorm: 'artist a',
          albumNorm: 'album y',
          genreNorm: 'melody',
          strategy: 'same_artist'
        ),
        (
          track: b1,
          score: 92.0,
          artistNorm: 'artist b',
          albumNorm: 'album z',
          genreNorm: 'indie',
          strategy: 'same_genre'
        ),
        (
          track: c1,
          score: 90.0,
          artistNorm: 'artist c',
          albumNorm: 'album w',
          genreNorm: 'acoustic',
          strategy: 'related_genre'
        ),
      ];

      final picked = RecommendationService.selectDiverseUpcoming(
        pool: pool,
        limit: 5,
        maxTracksPerArtist: 2,
        seedArtistNorm: 'artist a',
        seedAlbumNorm: 'album x',
        seedGenreNorm: 'melody',
      );

      // Hard cap: max 2 tracks from Artist A (a3 excluded).
      expect(picked.where((t) => t.artist == 'Artist A').length, 2);
      expect(picked.length, 4);
      // First track must NOT be another consecutive Artist A / Album X / Melody song.
      expect(picked.first.artist, isNot('Artist A'));
      // Queue includes multiple artists, albums, and genres.
      expect(picked.map((t) => t.artist).toSet().length, 3);
      expect(picked.map((t) => (t as Track).albumName).toSet().length, 4);
      expect(picked.map((t) => (t as Track).genre).toSet().length, 3);
    });

    test(
        'preserves different songs by the same artist up to maxTracksPerArtist',
        () {
      const s1 = Track(
        id: 'youtube_s1111111111',
        title: 'First Melody',
        artist: 'Same Artist',
        imageUrl: '',
        duration: '3:30',
      );
      const s2 = Track(
        id: 'youtube_s2222222222',
        title: 'Second Anthem',
        artist: 'Same Artist',
        imageUrl: '',
        duration: '3:45',
      );

      final picked = RecommendationService.selectDiverseUpcoming(
        pool: [
          (
            track: s1,
            score: 80.0,
            artistNorm: 'same artist',
            albumNorm: '',
            genreNorm: '',
            strategy: 'same_artist'
          ),
          (
            track: s2,
            score: 75.0,
            artistNorm: 'same artist',
            albumNorm: '',
            genreNorm: '',
            strategy: 'same_artist'
          ),
        ],
        limit: 5,
        maxTracksPerArtist: 2,
      );

      expect(picked.length, 2);
      expect(picked.map((t) => t.id), containsAll([s1.id, s2.id]));
    });

    test('empty pool returns empty list with zero junk filler', () {
      final picked = RecommendationService.selectDiverseUpcoming(
        pool: const [],
        limit: 10,
      );
      expect(picked, isEmpty);
    });
  });
}
