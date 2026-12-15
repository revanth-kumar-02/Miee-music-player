import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/query_relevance_evaluator.dart';
import 'package:Miee/features/search/domain/top_result_selector.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

void main() {
  group('Brooklyn Baby & case-insensitive exact song TopResult regression', () {
    const obscureHomonym = ArtistModel(
      id: 'dz_1',
      name: 'Brooklyn Baby',
      imageUrl: '',
      fanCount: 199,
      languages: ['English'],
    );
    const prominentArtist = ArtistModel(
      id: 'dz_lana',
      name: 'Lana Del Rey',
      imageUrl: '',
      fanCount: 5824851,
      languages: ['English'],
    );
    const brooklynBabySong = YouTubeVideo(
      id: 'yt_bb0000001',
      title: 'Brooklyn Baby',
      canonicalTitle: 'Brooklyn Baby',
      channelTitle: 'Lana Del Rey',
      canonicalArtist: 'Lana Del Rey',
      thumbnailUrl: '',
      duration: '5:53',
      viewCount: '100000000',
    );

    test(
        'lowercase "brooklyn baby" selects exact song over obscure homonym artist',
        () {
      final result = TopResultSelector.select(
        query: 'brooklyn baby',
        filter: 'All',
        artists: const [prominentArtist, obscureHomonym],
        songs: const [brooklynBabySong],
      );
      expect(result.kind, equals(TopResultKind.song));
      expect(result.song?.id, equals('yt_bb0000001'));
    });

    test(
        'obscure homonym artist (<50k fans, non-curated) never becomes Top Result even when songs are empty',
        () {
      final result = TopResultSelector.select(
        query: 'brooklyn baby',
        filter: 'All',
        artists: const [obscureHomonym],
        songs: const [],
        isSongsLoading: false,
      );
      expect(result.kind, equals(TopResultKind.none));
    });

    test(
        'prominent/curated artist still wins Top Result when searched by artist name',
        () {
      final result = TopResultSelector.select(
        query: 'lana del rey',
        filter: 'All',
        artists: const [prominentArtist, obscureHomonym],
        songs: const [brooklynBabySong],
      );
      expect(result.kind, equals(TopResultKind.artist));
      expect(result.artist?.name, equals('Lana Del Rey'));
    });

    test(
        'case-insensitive relevance holds across English, Tamil, and Malayalam song queries',
        () {
      const cases = [
        (
          query: 'brooklyn baby',
          title: 'Brooklyn Baby',
          artist: 'Lana Del Rey'
        ),
        (
          query: 'BROOKLYN BABY',
          title: 'Brooklyn Baby',
          artist: 'Lana Del Rey'
        ),
        (
          query: 'aathiram',
          title: 'Aathiram (From "Scene")',
          artist: 'Sushin Shyam'
        ),
        (
          query: 'aeroplane',
          title: 'Aeroplane (From "Scene")',
          artist: 'Sushin Shyam'
        ),
        (
          query: "killin' 'em",
          title: "Killin' 'em (From \"Scene\")",
          artist: 'Sushin Shyam'
        ),
      ];
      for (final c in cases) {
        final v = YouTubeVideo(
          id: 'vid00000001',
          title: c.title,
          channelTitle: c.artist,
          thumbnailUrl: '',
          duration: '3:30',
          viewCount: '50000',
        );
        expect(
          QueryRelevanceEvaluator.isCandidateRelevant(v, query: c.query),
          isTrue,
          reason:
              'Expected "${c.title}" to match "${c.query}" case-insensitively',
        );
      }
    });

    test(
        'Artists filter tab picks Lana Del Rey instead of obscure Brooklyn Baby homonym',
        () {
      final result = TopResultSelector.select(
        query: 'brooklyn baby',
        filter: 'Artists',
        artists: const [prominentArtist, obscureHomonym],
        songs: const [brooklynBabySong],
      );
      expect(result.kind, equals(TopResultKind.artist));
      expect(result.artist?.name, equals('Lana Del Rey'));
    });

    test(
        'mergeAndDeduplicateArtists suppresses obscure song-title homonyms when strong artist exists',
        () {
      const zeroFan1 = ArtistModel(
          id: 'dz_2', name: 'Brooklyn Baby', imageUrl: '', fanCount: 0);
      const zeroFan2 = ArtistModel(
          id: 'mb_1', name: 'brooklynbaby', imageUrl: '', fanCount: 0);
      const zeroFan3 = ArtistModel(
          id: 'it_1', name: 'BABY BROOKLYN', imageUrl: '', fanCount: 0);

      final merged = SearchRepository.mergeAndDeduplicateArtists(
        curatedAndDeezer: const [
          prominentArtist,
          obscureHomonym,
          zeroFan1,
          zeroFan2
        ],
        itunesArtists: const [zeroFan3],
        query: 'brooklyn baby',
        verifiedInferredArtistIds: const {'dz_lana'},
      );
      expect(merged.map((a) => a.name).toList(), equals(['Lana Del Rey']));
    });

    test(
        'mergeAndDeduplicateArtists preserves legitimate independent artists when searched directly',
        () {
      const indieArtist = ArtistModel(
        id: 'dz_indie',
        name: 'Indie Bedroom Act',
        imageUrl: '',
        fanCount: 180,
        languages: ['English'],
      );
      final merged = SearchRepository.mergeAndDeduplicateArtists(
        curatedAndDeezer: const [indieArtist],
        query: 'Indie Bedroom Act',
      );
      expect(merged.map((a) => a.name).toList(), equals(['Indie Bedroom Act']));
    });
  });
}
