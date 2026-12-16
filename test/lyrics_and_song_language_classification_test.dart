import 'package:Miee/features/lyrics/data/lyrics_repository.dart';
import 'package:Miee/features/lyrics/domain/lyrics_search_query_builder.dart';
import 'package:Miee/features/lyrics/domain/lyrics_validator.dart';
import 'package:Miee/features/search/data/playback_source_resolver.dart';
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
  group('SongLanguageClassifier', () {
    test('classifies Tamil, Telugu, Hindi, and Indic script variants accurately', () {
      const tamilVideo = YouTubeVideo(
        id: 'yt_1',
        title: 'Alaakaa Loova (From "OM Chapter 1: Udhiram - The Blood Wood")',
        channelTitle: 'Sai Abhyankkar, Rokesh',
        thumbnailUrl: '',
        duration: '3:36',
        viewCount: '1M',
      );
      expect(SongLanguageClassifier.classifyVideo(tamilVideo), equals('Tamil'));

      const teluguVideo = YouTubeVideo(
        id: 'yt_2',
        title: 'Alaakaa Loova (Telugu) - Lyric Video',
        channelTitle: 'Aditya Music',
        thumbnailUrl: '',
        duration: '3:36',
        viewCount: '500K',
      );
      expect(SongLanguageClassifier.classifyVideo(teluguVideo), equals('Telugu'));

      const teluguDashVideo = YouTubeVideo(
        id: 'yt_3',
        title: 'Alaakaa Loova - Telugu Version',
        channelTitle: 'Think Music',
        thumbnailUrl: '',
        duration: '3:36',
        viewCount: '200K',
      );
      expect(SongLanguageClassifier.classifyVideo(teluguDashVideo), equals('Telugu'));

      expect(
        SongLanguageClassifier.classifyText(title: 'అలాకా లూవా'),
        equals('Telugu'),
      );
      expect(
        SongLanguageClassifier.classifyText(title: 'அலாக்கா லூவா'),
        equals('Tamil'),
      );
      expect(
        SongLanguageClassifier.classifyText(
          title: 'Untagged Track',
          channelTitle: 'Anirudh Ravichander',
        ),
        isNull,
      );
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

  group('PlaybackSourceResolver unrequested dub veto', () {
    test('penalizes "- Hindi)" dubbed YouTube upload for Tamil track', () {
      final resolver = PlaybackSourceResolver();
      const hindiCandidate = YouTubeVideo(
        id: '5weVphsWJ-A',
        title: 'Alaakaa Loova (From "O.M: Operation Mole - Hindi")',
        rawTitle: 'Alaakaa Loova (From "O.M: Operation Mole - Hindi")',
        channelTitle: 'Sai Abhyankkar - Topic',
        rawChannelTitle: 'Sai Abhyankkar - Topic',
        thumbnailUrl: '',
        duration: '3:30',
        viewCount: '',
      );
      const tamilCandidate = YouTubeVideo(
        id: 'tamil_id_12',
        title: 'Alaakaa Loova (From "O.M: Operation Mole")',
        rawTitle: 'Alaakaa Loova (From "O.M: Operation Mole")',
        channelTitle: 'Sai Abhyankkar - Topic',
        rawChannelTitle: 'Sai Abhyankkar - Topic',
        thumbnailUrl: '',
        duration: '3:30',
        viewCount: '',
      );

      final hindiScore = resolver.evaluateCandidateInternal(
        candidate: hindiCandidate,
        cleanTitle: 'Alaakaa Loova (From "O.M: Operation Mole")',
        cleanArtist: 'Sai Abhyankkar & Rokesh',
        targetDurationSec: 210,
      );
      final tamilScore = resolver.evaluateCandidateInternal(
        candidate: tamilCandidate,
        cleanTitle: 'Alaakaa Loova (From "O.M: Operation Mole")',
        cleanArtist: 'Sai Abhyankkar & Rokesh',
        targetDurationSec: 210,
      );

      expect(tamilScore.score, greaterThan(hindiScore.score));
      expect(hindiScore.score, lessThan(0));
    });
  });
}
