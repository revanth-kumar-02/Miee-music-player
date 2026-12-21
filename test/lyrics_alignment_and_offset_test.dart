import 'package:Miee/features/lyrics/data/lyrics_repository.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/lyrics/domain/lyrics_validator.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _StubAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    _encodeJson(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

String _encodeJson(Object? value) {
  if (value == null) return 'null';
  if (value is bool || value is num) return value.toString();
  if (value is String) {
    final escaped = value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
    return '"$escaped"';
  }
  if (value is List) {
    return '[${value.map(_encodeJson).join(',')}]';
  }
  if (value is Map) {
    final entries = value.entries
        .map((e) => '${_encodeJson(e.key.toString())}:${_encodeJson(e.value)}');
    return '{${entries.join(',')}}';
  }
  throw UnsupportedError('Unsupported JSON value: $value');
}

const _sampleSyncedLrc = '''
[00:10.00]Rathinamo line one
[00:20.00]Rathinamo line two
[00:30.00]Rathinamo line three
''';

void main() {
  group('LyricsValidator — identity vs duration separation', () {
    test(
        'classifies exact (0-2s), close (3-5s), moderate (6-15s), substantial (16-60s), and >60s tiers',
        () {
      final exact = LyricsValidator.evaluateMatch(
        queryTrackName: 'Rathinamo',
        candidateTrackName: 'Rathinamo',
        queryArtistName: 'Saurav Srisan',
        candidateArtistName: 'Saurav Srisan',
        queryDuration: const Duration(seconds: 190),
        candidateDuration: const Duration(seconds: 192),
      );
      expect(exact.isValid, isTrue);
      expect(exact.durationTier, DurationMatchTier.exact);
      expect(exact.needsSyncReview, isFalse);

      final close = LyricsValidator.evaluateMatch(
        queryTrackName: 'Rathinamo',
        candidateTrackName: 'Rathinamo',
        queryArtistName: 'Saurav Srisan',
        candidateArtistName: 'Saurav Srisan',
        queryDuration: const Duration(seconds: 190),
        candidateDuration: const Duration(seconds: 195),
      );
      expect(close.isValid, isTrue);
      expect(close.durationTier, DurationMatchTier.close);
      expect(close.needsSyncReview, isFalse);

      final moderate = LyricsValidator.evaluateMatch(
        queryTrackName: 'Rathinamo',
        candidateTrackName: 'Rathinamo',
        queryArtistName: 'Saurav Srisan',
        candidateArtistName: 'Saurav Srisan',
        queryDuration: const Duration(seconds: 190),
        candidateDuration: const Duration(seconds: 205),
      );
      expect(moderate.isValid, isTrue);
      expect(moderate.durationTier, DurationMatchTier.moderate);
      expect(moderate.issues, contains(LyricsValidationIssue.durationMismatch));
      expect(moderate.needsSyncReview, isFalse);

      final substantial = LyricsValidator.evaluateMatch(
        queryTrackName: 'Rathinamo',
        candidateTrackName: 'Rathinamo',
        queryArtistName: 'Saurav Srisan',
        candidateArtistName: 'Saurav Srisan',
        queryDuration: const Duration(seconds: 245), // youtube_Wesi_E8xWnQ
        candidateDuration: const Duration(seconds: 190), // LRCLIB 55s diff
      );
      expect(substantial.isValid, isTrue);
      expect(substantial.durationTier, DurationMatchTier.substantial);
      expect(substantial.durationDiff, const Duration(seconds: 55));
      expect(substantial.needsSyncReview, isTrue);
      expect(
          substantial.issues, contains(LyricsValidationIssue.durationMismatch));

      final high = LyricsValidator.evaluateMatch(
        queryTrackName: 'Rathinamo',
        candidateTrackName: 'Rathinamo',
        queryArtistName: 'Saurav Srisan',
        candidateArtistName: 'Saurav Srisan',
        queryDuration: const Duration(seconds: 265),
        candidateDuration: const Duration(seconds: 190),
      );
      expect(high.isValid, isTrue);
      expect(high.durationTier, DurationMatchTier.highUncertainty);
      expect(high.needsSyncReview, isTrue);
    });

    test(
        'missing duration marks result provisional without rejecting strong identity',
        () {
      final res = LyricsValidator.evaluateMatch(
        queryTrackName: 'Monica',
        candidateTrackName: 'Monica',
        queryArtistName: 'Anirudh Ravichander',
        candidateArtistName: 'Anirudh Ravichander',
      );
      expect(res.isValid, isTrue);
      expect(res.isProvisional, isTrue);
      expect(res.durationTier, DurationMatchTier.missing);
      expect(res.issues, contains(LyricsValidationIssue.missingDuration));
    });

    test('hard-rejects wrong artist even with exact duration match', () {
      final res = LyricsValidator.evaluateMatch(
        queryTrackName: 'Rathinamo',
        candidateTrackName: 'Rathinamo',
        queryArtistName: 'Saurav Srisan',
        candidateArtistName: 'Completely Different Artist',
        queryDuration: const Duration(seconds: 190),
        candidateDuration: const Duration(seconds: 190),
      );
      expect(res.isValid, isFalse);
      expect(res.issues, contains(LyricsValidationIssue.artistMismatch));
    });

    test('hard-rejects male/female version mismatch', () {
      final res = LyricsValidator.evaluateMatch(
        queryTrackName: 'Rathinamo (Male Version)',
        candidateTrackName: 'Rathinamo (Female Version)',
        queryArtistName: 'Saurav Srisan',
        candidateArtistName: 'Saurav Srisan',
        queryDuration: const Duration(seconds: 190),
        candidateDuration: const Duration(seconds: 190),
      );
      expect(res.isValid, isFalse);
      expect(res.issues, contains(LyricsValidationIssue.versionMismatch));
    });

    test('hard-rejects instrumental candidate for vocal recording', () {
      final res = LyricsValidator.evaluateMatch(
        queryTrackName: 'Rathinamo',
        candidateTrackName: 'Rathinamo',
        queryArtistName: 'Saurav Srisan',
        candidateArtistName: 'Saurav Srisan',
        candidateIsInstrumental: true,
        queryIsInstrumental: false,
      );
      expect(res.isValid, isFalse);
      expect(res.issues, contains(LyricsValidationIssue.instrumentalMismatch));
    });
  });

  group('LrclibLyricsRepository — preserve timestamps & rank all candidates',
      () {
    test(
        '/api/get with 55s mismatch (Rathinamo 245s vs 190s) preserves synced timestamps and flags needsSyncReview',
        () async {
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        if (options.path.contains('/api/get')) {
          return _jsonResponse({
            'id': 4242,
            'trackName': 'Rathinamo',
            'artistName': 'Saurav Srisan',
            'duration': 190.0,
            'instrumental': false,
            'syncedLyrics': _sampleSyncedLrc,
            'plainLyrics': 'Rathinamo line one\nRathinamo line two',
          });
        }
        return _jsonResponse([]);
      });

      final repo = LrclibLyricsRepository(dio: dio);
      const track = Track(
        id: 'youtube_Wesi_E8xWnQ',
        title: 'Rathinamo',
        artist: 'Saurav Srisan',
        imageUrl: '',
        duration: '4:05',
      );

      final result = await repo.getLyrics(
        track,
        actualDuration: const Duration(seconds: 245),
      );

      expect(result.isSynced, isTrue);
      expect(result.lines.first.time, const Duration(seconds: 10));
      expect(result.lrclibId, 4242);
      expect(result.lrclibDuration, const Duration(seconds: 190));
      expect(result.durationMismatch, const Duration(seconds: 55));
      expect(result.needsSyncReview, isTrue);
      expect(result.source, 'lrclib_get_synced');
    });

    test(
        '/api/search prefers valid synced candidate over plain lyrics and rejects wrong-artist closest duration',
        () async {
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        if (options.path.contains('/api/get')) {
          return _jsonResponse({}, statusCode: 404);
        }
        return _jsonResponse([
          {
            'id': 1,
            'trackName': 'Rathinamo',
            'artistName': 'Wrong Artist',
            'duration': 245.0,
            'syncedLyrics': '[00:01.00]Wrong song',
          },
          {
            'id': 2,
            'trackName': 'Rathinamo',
            'artistName': 'Saurav Srisan',
            'duration': 190.0,
            'plainLyrics': 'Rathinamo plain only',
            'syncedLyrics': null,
          },
          {
            'id': 3,
            'trackName': 'Rathinamo',
            'artistName': 'Saurav Srisan, Tanisha Gnanavel',
            'duration': 190.0,
            'syncedLyrics': _sampleSyncedLrc,
          },
        ]);
      });

      final repo = LrclibLyricsRepository(dio: dio);
      const track = Track(
        id: 'youtube_Wesi_E8xWnQ',
        title: 'Rathinamo',
        artist: 'Saurav Srisan',
        imageUrl: '',
        duration: '4:05',
      );

      final result = await repo.getLyrics(
        track,
        actualDuration: const Duration(seconds: 245),
      );

      expect(result.isSynced, isTrue);
      expect(result.lrclibId, 3);
      expect(result.lines.first.text, 'Rathinamo line one');
    });

    test(
        'supports alternate credited artist matching (Aasamalli — Saurav Srisan / Tanisha Gnanavel)',
        () async {
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        if (options.path.contains('/api/get')) {
          return _jsonResponse({}, statusCode: 404);
        }
        return _jsonResponse([
          {
            'id': 77,
            'trackName': 'Aasamalli',
            'artistName': 'Tanisha Gnanavel',
            'duration': 224.0,
            'syncedLyrics': '[00:05.00]Aasamalli verse one',
          },
        ]);
      });

      final repo = LrclibLyricsRepository(dio: dio);
      const track = Track(
        id: 'youtube_C3toFCY8B3I',
        title: 'Aasamalli',
        artist: 'Saurav Srisan, Tanisha Gnanavel',
        imageUrl: '',
        duration: '3:44',
      );

      final result = await repo.getLyrics(
        track,
        actualDuration: const Duration(seconds: 224),
      );

      expect(result.isSynced, isTrue);
      expect(result.lrclibId, 77);
      expect(result.needsSyncReview, isFalse);
    });

    test(
        'plain-lyrics-only result stays unsynced with zero fabricated timestamps',
        () async {
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        if (options.path.contains('/api/get')) {
          return _jsonResponse({}, statusCode: 404);
        }
        return _jsonResponse([
          {
            'id': 90,
            'trackName': 'Unnaaleyy',
            'artistName': 'Saurav Srisan',
            'duration': 143.0,
            'plainLyrics': 'First line\nSecond line',
            'syncedLyrics': null,
          },
        ]);
      });

      final repo = LrclibLyricsRepository(dio: dio);
      const track = Track(
        id: 'youtube_QspT8tb2Xfc',
        title: 'Unnaaleyy',
        artist: 'Saurav Srisan',
        imageUrl: '',
        duration: '2:23',
      );

      final result = await repo.getLyrics(track);

      expect(result.isSynced, isFalse);
      expect(result.lines.length, 2);
      expect(result.lines.every((l) => l.time == Duration.zero), isTrue);
    });

    test(
        'different YouTube uploads and LRCLIB IDs produce distinct offset persistence keys',
        () {
      final k1 = LyricsSyncOffsetStore.buildKey(
        trackId: 'youtube_Wesi_E8xWnQ',
        youtubeVideoId: 'Wesi_E8xWnQ',
        lrclibId: 4242,
      );
      final k2 = LyricsSyncOffsetStore.buildKey(
        trackId: 'youtube_Lz-kg3ZQsGw',
        youtubeVideoId: 'Lz-kg3ZQsGw',
        lrclibId: 4242,
      );
      final k3 = LyricsSyncOffsetStore.buildKey(
        trackId: 'youtube_Wesi_E8xWnQ',
        youtubeVideoId: 'Wesi_E8xWnQ',
        lrclibId: 9999,
      );
      expect(k1, isNot(equals(k2)));
      expect(k1, isNot(equals(k3)));
    });
  });

  group('LyricsPlaybackContext — offset math & timeline lookup', () {
    test(
        'positive offset delays lyrics, negative offset advances lyrics, zero restores original',
        () {
      const basePos = Duration(seconds: 20);
      final lyrics = LyricParser.parseDetailed(_sampleSyncedLrc);

      // Zero offset: 20s -> line index 1 (00:20.00)
      const zeroCtx = LyricsPlaybackContext(
        trackId: 'youtube_Wesi_E8xWnQ',
        playbackPosition: basePos,
        lyricsOffset: Duration.zero,
      );
      expect(lyrics.findActiveLineIndex(zeroCtx.effectiveLyricsPosition), 1);

      // Positive +5s offset: effective pos 15s -> line index 0 (00:10.00) -> lyrics appear later
      const posCtx = LyricsPlaybackContext(
        trackId: 'youtube_Wesi_E8xWnQ',
        playbackPosition: basePos,
        lyricsOffset: Duration(seconds: 5),
      );
      expect(posCtx.effectiveLyricsPosition, const Duration(seconds: 15));
      expect(lyrics.findActiveLineIndex(posCtx.effectiveLyricsPosition), 0);

      // Negative -10s offset: effective pos 30s -> line index 2 (00:30.00) -> lyrics appear earlier
      const negCtx = LyricsPlaybackContext(
        trackId: 'youtube_Wesi_E8xWnQ',
        playbackPosition: basePos,
        lyricsOffset: Duration(seconds: -10),
      );
      expect(negCtx.effectiveLyricsPosition, const Duration(seconds: 30));
      expect(lyrics.findActiveLineIndex(negCtx.effectiveLyricsPosition), 2);
    });
  });
}
