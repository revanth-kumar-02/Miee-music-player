import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/features/lyrics/data/lyrics_repository.dart';
import 'package:Miee/features/lyrics/domain/lyrics_search_query_builder.dart';
import 'package:Miee/features/lyrics/domain/lyrics_validator.dart';
import 'package:Miee/features/recommendations/domain/music_language_service.dart';
import 'package:Miee/features/search/data/playback_source_resolver.dart';
import 'package:Miee/features/search/domain/search_deduplicator.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/song_language_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockLrclibAdapter implements HttpClientAdapter {
  final Map<String, dynamic> Function(RequestOptions options) handler;

  _MockLrclibAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final result = handler(options);
    final statusCode = result['status'] as int? ?? 200;
    final body = result['body'] as String? ?? '{}';
    return ResponseBody.fromString(
      body,
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('SongLanguageClassifier certainty model & MusicLanguageService', () {
    test('classifies explicit track tags as known and never guesses from artist alone', () {
      const explicitTamil = YouTubeVideo(
        id: 'wm_1',
        title: 'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Tamil]',
        rawTitle: 'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Tamil]',
        channelTitle: 'Sai Abhyankkar & Rokesh',
        thumbnailUrl: '',
        duration: '3:36',
        viewCount: 'Verified Song',
      );
      final tamilRes = SongLanguageClassifier.classifyVideoDetailed(explicitTamil);
      expect(tamilRes.isKnown, isTrue);
      expect(tamilRes.language, equals('Tamil'));

      const explicitHindi = YouTubeVideo(
        id: 'wm_2',
        title: 'Alaakaa Loova (From "O.M: Operation Mole - Hindi")',
        rawTitle: 'Alaakaa Loova (From "O.M: Operation Mole - Hindi")',
        channelTitle: 'Sai Abhyankkar, Kumaar & Romy',
        thumbnailUrl: '',
        duration: '3:30',
        viewCount: 'Verified Song',
      );
      final hindiRes = SongLanguageClassifier.classifyVideoDetailed(explicitHindi);
      expect(hindiRes.isKnown, isTrue);
      expect(hindiRes.language, equals('Hindi'));

      // Untagged track by a Tamil composer must NOT be falsely labeled Tamil
      const untagged = YouTubeVideo(
        id: 'wm_3',
        title: 'Alaakaa Loova (From "O.M: Operation Mole")',
        rawTitle: 'Alaakaa Loova (From "O.M: Operation Mole")',
        channelTitle: 'Sai Abhyankkar & Rokesh',
        thumbnailUrl: '',
        duration: '3:30',
        viewCount: 'Verified Song',
      );
      final untaggedRes = SongLanguageClassifier.classifyVideoDetailed(untagged);
      expect(untaggedRes.isKnown, isFalse);
      expect(untaggedRes.language, isNull);
      expect(SongLanguageClassifier.classifyVideo(untagged), isNull);
      expect(
        MusicLanguageService.detectLanguage(
          untagged.title,
          artist: untagged.channelTitle,
        ),
        equals('Unknown'),
      );
    });

    test('treats Unicode script and album tags as supporting, and conflicts as ambiguous', () {
      final scriptRes = SongLanguageClassifier.classifyTextDetailed(
        title: 'అలాకా లూవా',
      );
      expect(scriptRes.certainty, equals(LanguageCertainty.supporting));
      expect(scriptRes.isKnown, isFalse);
      expect(scriptRes.language, equals('Telugu'));

      final albumOnlyRes = SongLanguageClassifier.classifyTextDetailed(
        title: 'Track Title',
        albumName: 'Soundtrack (Malayalam)',
      );
      expect(albumOnlyRes.certainty, equals(LanguageCertainty.supporting));
      expect(albumOnlyRes.isKnown, isFalse);
      expect(albumOnlyRes.language, equals('Malayalam'));

      final conflictRes = SongLanguageClassifier.classifyTextDetailed(
        title: 'Song [Tamil]',
        albumName: 'Soundtrack [Telugu]',
      );
      expect(conflictRes.certainty, equals(LanguageCertainty.ambiguous));
      expect(conflictRes.language, isNull);
      expect(conflictRes.possibleLanguages, containsAll(['Tamil', 'Telugu']));
    });
  });

  group('SearchDeduplicator language variant preservation', () {
    test('does not merge explicit [Tamil] recording with untagged Unknown recording', () {
      const tamil = YouTubeVideo(
        id: 'wm_tamil',
        title: 'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Tamil]',
        rawTitle: 'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Tamil]',
        channelTitle: 'Sai Abhyankkar & Rokesh',
        thumbnailUrl: '',
        duration: '3:36',
        viewCount: 'Verified Song',
      );
      const untagged = YouTubeVideo(
        id: 'wm_untagged',
        title: 'Alaakaa Loova (From "O.M: Operation Mole")',
        rawTitle: 'Alaakaa Loova (From "O.M: Operation Mole")',
        channelTitle: 'Sai Abhyankkar & Rokesh',
        thumbnailUrl: '',
        duration: '3:30',
        viewCount: 'Verified Song',
      );
      const telugu = YouTubeVideo(
        id: 'wm_telugu',
        title: 'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Telugu]',
        rawTitle: 'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Telugu]',
        channelTitle: 'Sai Abhyankkar, Chandra Bose',
        thumbnailUrl: '',
        duration: '3:36',
        viewCount: 'Verified Song',
      );

      final deduped = SearchDeduplicator.deduplicateAndRank(
        [tamil, untagged, telugu],
        query: 'Alaakaa Loova',
      );
      expect(deduped.map((v) => v.id), containsAll(['wm_tamil', 'wm_untagged', 'wm_telugu']));
    });
  });

  group('LyricsValidator language veto & SearchQueryBuilder', () {
    test('vetoes Telugu/Hindi/Malayalam/Kannada dubbed tags for Tamil composer when query has no tag', () {
      for (final tag in const ['Telugu', 'Hindi', 'Malayalam', 'Kannada']) {
        final res = LyricsValidator.evaluateMatch(
          queryTrackName: 'Alaakaa Loova',
          candidateTrackName: 'Alaakaa Loova [$tag]',
          queryArtistName: 'Sai Abhyankkar, Rokesh',
          candidateArtistName: 'Sai Abhyankkar',
        );
        expect(res.isValid, isFalse, reason: 'Expected [$tag] to be vetoed');
      }

      // Explicitly requested Telugu track allows [Telugu]
      final explicitTelugu = LyricsValidator.evaluateMatch(
        queryTrackName: 'Alaakaa Loova (Telugu)',
        candidateTrackName: 'Alaakaa Loova [Telugu]',
        queryArtistName: 'Sai Abhyankkar',
        candidateArtistName: 'Sai Abhyankkar',
      );
      expect(explicitTelugu.isValid, isTrue);
    });

    test('strips long (From "...") movie tags for studio LRCLIB lookup', () {
      final candidates = LyricsSearchQueryBuilder.buildCandidates(
        title: 'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood")',
        artist: 'Sai Abhyankkar, Rokesh',
      );
      expect(
        candidates.any((c) =>
            c.trackName == 'Alaakaa Loova' &&
            c.artistName == 'Sai Abhyankkar'),
        isTrue,
      );
    });
  });

  group('LrclibLyricsRepository script check & duration mismatch guard', () {
    test('rejects Telugu-script LRCLIB lyrics for a Tamil track', () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockLrclibAdapter((options) {
        if (options.path.contains('/api/get')) {
          return {
            'status': 200,
            'body':
                '{"trackName":"Alaakaa Loova","artistName":"Sai Abhyankkar","duration":216,"plainLyrics":"అలాకా లూవా తెలుగు పాట"}',
          };
        }
        return {'status': 200, 'body': '[]'};
      });

      final repo = LrclibLyricsRepository(dio: dio);
      const track = Track(
        id: 'local_1',
        title: 'Alaakaa Loova',
        artist: 'Sai Abhyankkar',
        duration: '3:36',
        filePath: '',
        imageUrl: '',
      );

      final result = await repo.getLyrics(track);
      expect(result.isEmpty, isTrue);
    });

    test('downgrades >15s duration mismatch to unsynchronized studio lyrics', () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockLrclibAdapter((options) {
        if (options.path.contains('/api/get')) {
          return {
            'status': 200,
            'body':
                '{"trackName":"Alaakaa Loova","artistName":"Sai Abhyankkar","duration":210,"syncedLyrics":"[00:10.00] Alaakaa Loova line one\\n[00:20.00] Line two"}',
          };
        }
        return {'status': 200, 'body': '[]'};
      });

      final repo = LrclibLyricsRepository(dio: dio);
      const track = Track(
        id: 'local_2',
        title: 'Alaakaa Loova',
        artist: 'Sai Abhyankkar',
        duration: '4:12', // 42s longer than 3:30 studio audio
        filePath: '',
        imageUrl: '',
      );

      final result = await repo.getLyrics(track);
      expect(result.isEmpty, isFalse);
      expect(result.isSynced, isFalse);
      expect(result.lines.first.text, equals('Alaakaa Loova line one'));
    });
  });

  group('PlaybackSourceResolver language confidence & Alaakaa Loova regression', () {
    test('separates identity and language confidence, rejects 5weVphsWJ-A, and marks K8be7ODBRlo uncertain for Tamil target', () {
      final resolver = PlaybackSourceResolver();
      const targetTitle =
          'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Tamil]';
      const targetArtist = 'Sai Abhyankkar & Rokesh';

      const hindiExplicit = YouTubeVideo(
        id: '5weVphsWJ-A',
        title: 'Alaakaa Loova (From "O.M: Operation Mole - Hindi")',
        rawTitle: 'Alaakaa Loova (From "O.M: Operation Mole - Hindi")',
        channelTitle: 'Sai Abhyankkar - Topic',
        rawChannelTitle: 'Sai Abhyankkar - Topic',
        thumbnailUrl: '',
        duration: '3:30',
        viewCount: '',
      );
      const untaggedDub = YouTubeVideo(
        id: 'K8be7ODBRlo',
        title:
            'ALAKAA LOOVA – Official Video Song | O.M – Operation Mole | Dhanush | Sai Abhyankkar',
        rawTitle:
            'ALAKAA LOOVA – Official Video Song | O.M – Operation Mole | Dhanush | Sai Abhyankkar',
        channelTitle: 'Vijay Victory Entertainments',
        rawChannelTitle: 'Vijay Victory Entertainments',
        thumbnailUrl: '',
        duration: '3:30',
        viewCount: '',
      );
      const verifiedTamil = YouTubeVideo(
        id: 'tamil_cand_1',
        title:
            'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Tamil]',
        rawTitle:
            'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood") [Tamil]',
        channelTitle: 'Sai Abhyankkar - Topic',
        rawChannelTitle: 'Sai Abhyankkar - Topic',
        thumbnailUrl: '',
        duration: '3:36',
        viewCount: '',
      );

      final hindiScore = resolver.evaluateCandidateInternal(
        candidate: hindiExplicit,
        cleanTitle: targetTitle,
        cleanArtist: targetArtist,
        targetDurationSec: 216,
        expectedLanguage: 'Tamil',
      );
      expect(hindiScore.languageConfidence,
          equals(CandidateLanguageConfidence.contradiction));
      expect(hindiScore.score, lessThan(0));

      final untaggedScore = resolver.evaluateCandidateInternal(
        candidate: untaggedDub,
        cleanTitle: targetTitle,
        cleanArtist: targetArtist,
        targetDurationSec: 216,
        expectedLanguage: 'Tamil',
      );
      expect(untaggedScore.languageConfidence,
          equals(CandidateLanguageConfidence.uncertain));
      expect(untaggedScore.hasLanguageCorroboration, isFalse);

      final tamilScore = resolver.evaluateCandidateInternal(
        candidate: verifiedTamil,
        cleanTitle: targetTitle,
        cleanArtist: targetArtist,
        targetDurationSec: 216,
        expectedLanguage: 'Tamil',
      );
      expect(tamilScore.languageConfidence,
          equals(CandidateLanguageConfidence.verifiedMatch));
      expect(tamilScore.hasLanguageCorroboration, isTrue);
      expect(tamilScore.score, greaterThan(untaggedScore.score));
    });

    test('verified language match outranks higher-identity uncertain candidate, and cache isolates languages', () async {
      final searchQueries = <String>[];
      final fakeRepo = _FakeSearchYouTubeRepo((query) {
        searchQueries.add(query);
        if (query.toLowerCase().contains('hindi')) {
          return const [
            YouTubeVideo(
              id: 'hindiVid001',
              title: 'Echoes of Rain (Hindi Version)',
              rawTitle: 'Echoes of Rain (Hindi Version)',
              channelTitle: 'ComposerX - Topic',
              rawChannelTitle: 'ComposerX - Topic',
              thumbnailUrl: '',
              duration: '3:40',
              viewCount: '1M',
            ),
          ];
        }
        return const [
          YouTubeVideo(
            id: 'uncertain01',
            title: 'Echoes of Rain (Official Video)',
            rawTitle: 'Echoes of Rain (Official Video)',
            channelTitle: 'ComposerX - Topic',
            rawChannelTitle: 'ComposerX - Topic',
            thumbnailUrl: '',
            duration: '3:40',
            viewCount: '5M',
          ),
          YouTubeVideo(
            id: 'tamilVid001',
            title: 'Echoes of Rain [Tamil]',
            rawTitle: 'Echoes of Rain [Tamil]',
            channelTitle: 'ComposerX',
            rawChannelTitle: 'ComposerX',
            thumbnailUrl: '',
            duration: '3:40',
            viewCount: '500K',
          ),
        ];
      });

      final resolver = PlaybackSourceResolver.withRepository(fakeRepo);
      final tamilResult = await resolver.resolveCandidate(
        title: 'Echoes of Rain [Tamil]',
        artist: 'ComposerX',
        durationStr: '3:40',
        album: 'Monsoon Tales (Tamil)',
      );
      expect(tamilResult?.id, equals('tamilVid001'));

      // Hindi query with same base title/artist/duration must NOT hit Tamil cache
      final hindiResult = await resolver.resolveCandidate(
        title: 'Echoes of Rain [Hindi]',
        artist: 'ComposerX',
        durationStr: '3:40',
        album: 'Monsoon Tales (Hindi)',
      );
      expect(hindiResult?.id, equals('hindiVid001'));
    });

    test('falls back to best uncertain candidate when all candidates lack language tags, and handles unknown expected language', () async {
      final fakeRepo = _FakeSearchYouTubeRepo((_) => const [
            YouTubeVideo(
              id: 'onlyUncert1',
              title: 'Midnight Raga - Official Audio',
              rawTitle: 'Midnight Raga - Official Audio',
              channelTitle: 'ArtistY - Topic',
              rawChannelTitle: 'ArtistY - Topic',
              thumbnailUrl: '',
              duration: '4:00',
              viewCount: '100K',
            ),
          ]);

      final resolver = PlaybackSourceResolver.withRepository(fakeRepo);
      final knownWithOnlyUncertain = await resolver.resolveCandidate(
        title: 'Midnight Raga [Kannada]',
        artist: 'ArtistY',
        durationStr: '4:00',
      );
      expect(knownWithOnlyUncertain?.id, equals('onlyUncert1'));

      final unknownExpected = await resolver.resolveCandidate(
        title: 'Midnight Raga',
        artist: 'ArtistY',
        durationStr: '4:00',
      );
      expect(unknownExpected?.id, equals('onlyUncert1'));
    });
  });
}

class _FakeSearchYouTubeRepo extends YouTubeRepository {
  final List<YouTubeVideo> Function(String query) _onSearch;

  _FakeSearchYouTubeRepo(this._onSearch);

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false, dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    return _onSearch(query);
  }
}
