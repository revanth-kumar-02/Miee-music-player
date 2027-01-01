import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/lyrics/data/lyrics_repository.dart';
import 'package:Miee/features/lyrics/domain/lyrics_validator.dart';
import 'package:Miee/features/youtube/domain/music_item.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttpClientAdapter implements HttpClientAdapter {
  _FakeHttpClientAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }
}

ResponseBody _jsonResponse(Object data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

MusicItem _track({
  required String id,
  required String title,
  required String artist,
  String? duration,
  String? album,
}) {
  return MusicItem(
    id: id,
    title: title,
    artist: artist,
    duration: duration,
    album: album,
    thumbnailUrl: '',
    isLocal: false,
    isYoutube: false,
  );
}

const _englishAeroplaneLyrics = '''
[00:10.00] From your bed
[00:14.00] In the hospital to mine
[00:18.00] And when it rained
[00:22.00] I had been hungry
[00:26.00] So I ate what I could find
[00:30.00] But now it is all a memory
[00:34.00] And I wish I had the time to start again
[00:39.00] They took me up in a big aeroplane
''';

const _tamilLyrics = '''
[00:10.00] வாழித்துணையே என் நெஞ்சம்
[00:15.00] உன் நினைவில் மிதக்குது
[00:20.00] காற்றில் வரும் இசை போல
[00:25.00] உன் குரலே கேட்குது
''';

const _tamilMixedLyrics = '''
[00:10.00] ஏரோப்ளேன் பறக்குது வானத்தில்
[00:15.00] Come on baby take my hand tonight
[00:20.00] என் மனசு உன் பின்னாலே போகுது
[00:25.00] Living life with no regrets
''';

const _teluguLyrics = '''
[00:10.00] నా గుండెలో నీ పాట వినిపిస్తుంది
[00:15.00] కలలన్నీ నిజమై ఎదురయ్యాయి
''';

const _hindiLyrics = '''
[00:10.00] तेरे बिना ये दिल कहीं लगता नहीं
[00:15.00] यादों के साये में जी रहे हैं हम
''';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Batch 7.2 — LyricsValidator Strict Matching & Record Labels', () {
    test(
        'rejects unrelated English Aeroplane for Tamil Think Music India & Paal Dabba',
        () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Aeroplane',
        queryArtistName: 'Think Music India and Paal Dabba',
        queryDuration: const Duration(seconds: 230),
        candidateTrackName: 'Aeroplane',
        candidateArtistName: 'Some English Band',
        candidateDuration: const Duration(seconds: 230),
      );

      expect(result.isValid, isFalse);
      expect(result.artistScore, equals(0.0));
      expect(result.issues, contains(LyricsValidationIssue.artistMismatch));
    });

    test('strips known record labels so label name never matches as performer',
        () {
      final stripped =
          LyricsValidator.stripRecordLabels('Think Music India and Paal Dabba');
      expect(stripped, equals(['paal dabba']));

      final labelOnly =
          LyricsValidator.stripRecordLabels('Sony Music South & Think Music');
      expect(labelOnly, isEmpty);

      // Two songs sharing only a record label must NOT count as artist match.
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Aeroplane',
        queryArtistName: 'Think Music India and Paal Dabba',
        queryDuration: const Duration(seconds: 230),
        candidateTrackName: 'Aeroplane',
        candidateArtistName: 'Think Music India and Other Singer',
        candidateDuration: const Duration(seconds: 230),
      );
      expect(result.isValid, isFalse);
      expect(result.artistScore, equals(0.0));
    });

    test(
        'allows album-confirmed soundtrack artist mismatch only with exact title & tight duration',
        () {
      final matched = LyricsValidator.evaluateMatch(
        queryTrackName: 'Vazhithunaiye',
        queryArtistName: 'Pradeep Ranganathan',
        queryDuration: const Duration(seconds: 223),
        queryAlbum: 'Dragon (Original Motion Picture Soundtrack)',
        candidateTrackName: 'Vazhithunaiye',
        candidateArtistName: 'Leon James, Sid Sriram',
        candidateDuration: const Duration(seconds: 224),
        candidateAlbum: 'Dragon',
      );
      expect(matched.isValid, isTrue);

      // Without matching album, conflicting artist must be rejected even for long titles.
      final rejected = LyricsValidator.evaluateMatch(
        queryTrackName: 'Vazhithunaiye',
        queryArtistName: 'Pradeep Ranganathan',
        queryDuration: const Duration(seconds: 223),
        queryAlbum: 'Dragon',
        candidateTrackName: 'Vazhithunaiye',
        candidateArtistName: 'Unrelated Artist',
        candidateDuration: const Duration(seconds: 224),
        candidateAlbum: 'Completely Different Album',
      );
      expect(rejected.isValid, isFalse);
    });

    test('matches featured artists and strips label credits cleanly', () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Aeroplane',
        queryArtistName: 'Think Music India and Paal Dabba',
        queryDuration: const Duration(seconds: 230),
        candidateTrackName: 'Aeroplane (feat. Gana Bala)',
        candidateArtistName: 'Paal Dabba, Gana Bala',
        candidateDuration: const Duration(seconds: 231),
      );

      expect(result.isValid, isTrue);
      expect(result.artistScore, greaterThanOrEqualTo(0.85));
    });

    test('handles same title with different recordings and version mismatch',
        () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Aeroplane',
        queryArtistName: 'Paal Dabba',
        queryDuration: const Duration(seconds: 230),
        candidateTrackName: 'Aeroplane - Acoustic',
        candidateArtistName: 'Paal Dabba',
        candidateDuration: const Duration(seconds: 230),
      );

      expect(result.isValid, isFalse);
      expect(result.issues, contains(LyricsValidationIssue.versionMismatch));
    });

    test('rejects similar titles with different artists', () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Golden Hour',
        queryArtistName: 'JVKE',
        queryDuration: const Duration(seconds: 209),
        candidateTrackName: 'Golden Hours',
        candidateArtistName: 'Another Artist',
        candidateDuration: const Duration(seconds: 209),
      );

      expect(result.isValid, isFalse);
    });

    test('requires strong identity when duration diverges substantially', () {
      final strong = LyricsValidator.evaluateMatch(
        queryTrackName: 'Aeroplane',
        queryArtistName: 'Paal Dabba',
        queryDuration: const Duration(seconds: 230),
        candidateTrackName: 'Aeroplane',
        candidateArtistName: 'Paal Dabba',
        candidateDuration: const Duration(seconds: 255),
      );
      expect(strong.isValid, isTrue);
      expect(strong.needsSyncReview, isTrue);
    });
  });

  group('Batch 7.2 — Language & Script Compatibility', () {
    test('accepts Tamil script lyrics for Tamil track', () {
      expect(
        LyricsValidator.detectCandidateScriptLanguage(_tamilLyrics),
        equals('ta'),
      );
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: _tamilLyrics,
          expectedLangCode: 'ta',
        ),
        isTrue,
      );
    });

    test(
        'rejects unrelated English prose for Tamil track without strong artist match',
        () {
      expect(
        LyricsValidator.looksLikeNaturalEnglishProse(_englishAeroplaneLyrics),
        isTrue,
      );
      expect(
        LyricsValidator.detectCandidateScriptLanguage(_englishAeroplaneLyrics),
        equals('en'),
      );
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: _englishAeroplaneLyrics,
          expectedLangCode: 'ta',
          hasStrongArtistMatch: false,
        ),
        isFalse,
      );
    });

    test('accepts English lyrics for English track', () {
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: _englishAeroplaneLyrics,
          expectedLangCode: 'en',
        ),
        isTrue,
      );
    });

    test('accepts Tamil transliteration when backed by strong artist match',
        () {
      const translit = '''
[00:10.00] Vazhithunaiye en nenjam un ninaivil
[00:15.00] Kaatril varum isai pola un kural
[00:20.00] Intha payanam mudiyatha kanavu
''';
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: translit,
          expectedLangCode: 'ta',
          hasStrongArtistMatch: true,
        ),
        isTrue,
      );
    });

    test('accepts Tamil-English mixed lyrics', () {
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: _tamilMixedLyrics,
          expectedLangCode: 'ta',
          hasStrongArtistMatch: false,
        ),
        isTrue,
      );
    });

    test(
        'accepts Telugu and Hindi lyrics for matching languages and rejects cross-Indic mismatch',
        () {
      expect(
        LyricsValidator.detectCandidateScriptLanguage(_teluguLyrics),
        equals('te'),
      );
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: _teluguLyrics,
          expectedLangCode: 'te',
        ),
        isTrue,
      );
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: _teluguLyrics,
          expectedLangCode: 'ta',
        ),
        isFalse,
      );

      expect(
        LyricsValidator.detectCandidateScriptLanguage(_hindiLyrics),
        equals('hi'),
      );
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: _hindiLyrics,
          expectedLangCode: 'hi',
        ),
        isTrue,
      );
      expect(
        LyricsValidator.isLyricLanguageCompatible(
          text: _hindiLyrics,
          expectedLangCode: 'ta',
        ),
        isFalse,
      );
    });
  });

  group('Batch 7.2 — LyricsRepository Search Selection & Cache Safety', () {
    test(
        'rejects wrong first search result and selects matching Tamil candidate',
        () async {
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpClientAdapter((options) {
        if (options.path.contains('/api/get')) {
          return _jsonResponse({'error': 'not found'}, statusCode: 404);
        }
        if (options.path.contains('/api/search')) {
          return _jsonResponse([
            {
              'id': 1,
              'trackName': 'Aeroplane',
              'artistName': 'English Band',
              'albumName': 'English Album',
              'duration': 230,
              'syncedLyrics': _englishAeroplaneLyrics,
            },
            {
              'id': 2,
              'trackName': 'Aeroplane',
              'artistName': 'Paal Dabba',
              'albumName': 'Aeroplane (Tamil)',
              'duration': 230,
              'syncedLyrics': _tamilMixedLyrics,
            },
          ]);
        }
        return _jsonResponse([], statusCode: 404);
      });

      final repo = LyricsRepository(dio: dio);
      final result = await repo.getLyrics(
        _track(
          id: 't_aero_1',
          title: 'Aeroplane (Tamil)',
          artist: 'Think Music India and Paal Dabba',
          duration: '3:50',
        ),
      );

      expect(result.isNotEmpty, isTrue);
      expect(result.lrclibId, equals(2));
      expect(
        result.lines.any((l) => l.text.contains('ஏரோப்ளேன்')),
        isTrue,
      );
    });

    test('returns empty when all search candidates are unrelated English songs',
        () async {
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpClientAdapter((options) {
        if (options.path.contains('/api/get')) {
          return _jsonResponse({
            'id': 99,
            'trackName': 'Aeroplane',
            'artistName': 'Unrelated English Artist',
            'duration': 230,
            'syncedLyrics': _englishAeroplaneLyrics,
          });
        }
        return _jsonResponse([
          {
            'id': 99,
            'trackName': 'Aeroplane',
            'artistName': 'Unrelated English Artist',
            'duration': 230,
            'syncedLyrics': _englishAeroplaneLyrics,
          },
        ]);
      });

      final repo = LyricsRepository(dio: dio);
      final result = await repo.getLyrics(
        _track(
          id: 't_aero_bad',
          title: 'Aeroplane (Tamil)',
          artist: 'Think Music India and Paal Dabba',
          duration: '3:50',
        ),
      );

      expect(result.isEmpty, isTrue);
    });

    test(
        'bypasses stale lyrics_cache_v1 entries and does not reuse across different artists',
        () async {
      SharedPreferences.setMockInitialValues({
        'lyrics_cache_v1': jsonEncode({
          'aeroplane|think music india and paal dabba|230': {
            'isSynced': true,
            'source': 'lrclib_search_synced',
            'lines': [
              {'timeMs': 10000, 'text': 'From your bed'},
            ],
          },
        }),
      });

      var networkCalls = 0;
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpClientAdapter((options) {
        networkCalls++;
        if (options.path.contains('/api/get')) {
          return _jsonResponse({'error': 'not found'}, statusCode: 404);
        }
        return _jsonResponse([]);
      });

      final repo = LyricsRepository(dio: dio);
      final result = await repo.getLyrics(
        _track(
          id: 't_aero_v2',
          title: 'Aeroplane',
          artist: 'Think Music India and Paal Dabba',
          duration: '3:50',
        ),
      );

      expect(networkCalls, greaterThan(0));
      expect(result.isEmpty, isTrue);
    });

    test('handles missing artist/duration metadata gracefully without crashing',
        () async {
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpClientAdapter((options) {
        if (options.path.contains('/api/get')) {
          return _jsonResponse({'error': 'not found'}, statusCode: 404);
        }
        return _jsonResponse([
          {
            'id': 50,
            'trackName': 'Vazhithunaiye',
            'artistName': 'Sid Sriram',
            'duration': 223,
            'syncedLyrics': _tamilLyrics,
          },
        ]);
      });

      final repo = LyricsRepository(dio: dio);
      final result = await repo.getLyrics(
        _track(
          id: 't_unknown_meta',
          title: 'Vazhithunaiye',
          artist: '',
          duration: null,
        ),
      );

      expect(result.isNotEmpty, isTrue);
      expect(result.lrclibId, equals(50));
    });
  });
}
