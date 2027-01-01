import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/lyrics/data/lyrics_repository.dart';
import 'package:Miee/features/lyrics/domain/lyrics_search_query_builder.dart';
import 'package:Miee/features/lyrics/domain/lyrics_validator.dart';
import 'package:Miee/shared/models/track.dart';

class _StubAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  int requestCount = 0;

  _StubAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requestCount++;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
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

Track _ytTrack({
  required String id,
  required String title,
  required String artist,
  required String duration,
  String? albumName,
}) {
  return Track(
    id: 'youtube_$id',
    title: title,
    artist: artist,
    imageUrl: 'https://example.com/$id.jpg',
    duration: duration,
    albumName: albumName,
    sourceProvider: 'youtube',
    sourceId: id,
  );
}

void main() {
  group('Batch 7.3 — YouTube Label + Performer Extraction', () {
    test('preserves performer when paired with record label channel', () {
      final candidates = LyricsSearchQueryBuilder.buildCandidates(
        title: 'Aeroplane',
        artist: 'Think Music India and Paal Dabba',
      );
      expect(candidates.any((c) => c.artistName == 'Paal Dabba'), isTrue);
      expect(
        candidates
            .any((c) => c.artistName.toLowerCase().contains('think music')),
        isFalse,
      );
    });

    test('strips label-only channel to empty artist for title-only fallback',
        () {
      final candidates = LyricsSearchQueryBuilder.buildCandidates(
        title: "Pokkiri Vijay's Dolu Dolu",
        artist: 'Universal Music South',
      );
      expect(candidates.every((c) => c.artistName.isEmpty), isTrue);
      expect(candidates.isNotEmpty, isTrue);
    });
  });

  group('Batch 7.3 — Real-World Soundtrack Validation & Safety', () {
    test(
        'accepts Alaakaa Loova when actor Dhanush is credited instead of Sai Abhyankkar',
        () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Alaakaa Loova (Tamil)',
        candidateTrackName: 'Alaakaa Loova',
        queryArtistName: 'Dhanush',
        candidateArtistName: 'Sai Abhyankkar, Rokesh',
        queryDuration: const Duration(seconds: 210),
        candidateDuration: const Duration(seconds: 210),
      );
      expect(result.isValid, isTrue, reason: result.reason);
    });

    test(
        'accepts Alaakaa Loova YouTube MV (4:12 = 252s) against LRCLIB studio track (3:30 = 210s)',
        () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Alaakaa Loova (Tamil)',
        candidateTrackName: 'Alaakaa Loova',
        queryArtistName: 'Dhanush',
        candidateArtistName: 'Sai Abhyankkar, Rokesh',
        queryDuration: const Duration(seconds: 252),
        candidateDuration: const Duration(seconds: 210),
      );
      expect(result.isValid, isTrue, reason: result.reason);
      expect(result.needsSyncReview, isTrue);
    });

    test(
        'accepts Vazhithunaiye when actor Pradeep Ranganathan is credited instead of Leon James',
        () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Vazhithunaiye',
        candidateTrackName: 'Vazhithunaiye',
        queryArtistName: 'Pradeep Ranganathan',
        candidateArtistName: 'Leon James',
        queryDuration: const Duration(seconds: 218),
        candidateDuration: const Duration(seconds: 218),
      );
      expect(result.isValid, isTrue, reason: result.reason);
    });

    test(
        'preserves Batch 7.2 Aeroplane rejection for unrelated English artist without album proof',
        () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Aeroplane',
        candidateTrackName: 'Aeroplane',
        queryArtistName: 'Think Music India and Paal Dabba',
        candidateArtistName: 'Red Hot Chili Peppers',
        queryDuration: const Duration(seconds: 168),
        candidateDuration: const Duration(seconds: 168),
      );
      expect(result.isValid, isFalse);
    });

    test('accepts real Paal Dabba Aeroplane when label is stripped', () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Aeroplane',
        candidateTrackName: 'Aeroplane',
        queryArtistName: 'Think Music India and Paal Dabba',
        candidateArtistName: 'Paal Dabba',
        queryDuration: const Duration(seconds: 168),
        candidateDuration: const Duration(seconds: 168),
      );
      expect(result.isValid, isTrue, reason: result.reason);
    });

    test('rejects unrelated foreign tracks for Dolu Dolu', () {
      final result = LyricsValidator.evaluateMatch(
        queryTrackName: 'Dolu Dolu',
        candidateTrackName: 'Dolu Gabe',
        queryArtistName: 'Universal Music South',
        candidateArtistName: 'J Martina',
        queryDuration: const Duration(seconds: 280),
        candidateDuration: const Duration(seconds: 99),
      );
      expect(result.isValid, isFalse);
    });
  });

  group('Batch 7.3 — End-to-End Repository Fallback & Timeout Retry', () {
    test(
        'resolves Alaakaa Loova via q= title-only fallback after artist-scoped search returns empty',
        () async {
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        if (options.path.endsWith('/api/get')) {
          return _jsonResponse({'message': 'Not Found'}, statusCode: 404);
        }
        if (options.path.endsWith('/api/search')) {
          final artist = options.queryParameters['artist_name'];
          final q = options.queryParameters['q'];
          if (artist != null && artist.toString().isNotEmpty) {
            return _jsonResponse([]);
          }
          if (q != null &&
              q.toString().toLowerCase().contains('alaakaa loova')) {
            return _jsonResponse([
              {
                'id': 41184264,
                'trackName': 'Alaakaa Loova',
                'artistName': 'Sai Abhyankkar, Rokesh',
                'albumName': 'Alaakaa Loova',
                'duration': 210,
                'syncedLyrics':
                    '[00:10.00] அலக்கா லூவா பாட்டு\n[00:15.00] ஆடுவோம் வாடா தோழா\n',
                'plainLyrics': 'அலக்கா லூவா பாட்டு\nஆடுவோம் வாடா தோழா',
              },
            ]);
          }
        }
        return _jsonResponse([]);
      });

      final repo = LrclibLyricsRepository(dio: dio);
      final track = _ytTrack(
        id: 'alaakaa0001',
        title: 'Alaakaa Loova (Tamil)',
        artist: 'Dhanush',
        duration: '3:30',
      );
      final lyrics = await repo.getLyrics(track);
      expect(lyrics.isNotEmpty, isTrue);
      expect(lyrics.isSynced, isTrue);
      expect(lyrics.lrclibId, 41184264);
    });

    test('retries transient connection timeout and resolves valid lyrics',
        () async {
      int attempts = 0;
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        attempts++;
        if (attempts == 1) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
          );
        }
        if (options.path.endsWith('/api/get')) {
          return _jsonResponse({
            'id': 33968822,
            'trackName': 'Vazhithunaiye',
            'artistName': 'Leon James',
            'albumName': 'Vazhithunaiye',
            'duration': 218,
            'syncedLyrics':
                '[00:08.00] வழித்துணையே வா\n[00:14.00] என்னோடு நீயே வா\n',
          });
        }
        return _jsonResponse([]);
      });

      final repo = LrclibLyricsRepository(dio: dio);
      final track = _ytTrack(
        id: 'vazhi000001',
        title: 'Vazhithunaiye',
        artist: 'Leon James',
        duration: '3:38',
      );
      final lyrics = await repo.getLyrics(track);
      expect(lyrics.isNotEmpty, isTrue);
      expect(lyrics.isSynced, isTrue);
      expect(attempts, greaterThanOrEqualTo(2));
    });
  });
}
