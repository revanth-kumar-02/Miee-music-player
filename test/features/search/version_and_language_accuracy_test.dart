import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:Miee/app/theme/app_theme.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/lyrics/data/lyrics_repository.dart';
import 'package:Miee/features/search/data/playback_source_resolver.dart';
import 'package:Miee/features/search/domain/search_deduplicator.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/recording_version_info.dart';
import 'package:Miee/features/youtube/domain/song_language_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/features/youtube/presentation/widgets/youtube_result_tile.dart';
import 'package:Miee/shared/models/track.dart';

class _FakePlayerController extends StateNotifier<PlaybackState>
    implements PlayerController {
  _FakePlayerController() : super(PlaybackState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubYouTubeRepository extends YouTubeRepository {
  final List<YouTubeVideo> stubResults;

  _StubYouTubeRepository(this.stubResults);

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false, dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    return stubResults;
  }
}

YouTubeVideo _video({
  required String id,
  required String title,
  required String channel,
  String duration = '3:30',
  int? views = 100000,
  String? album,
  String? canonicalArtist,
  String? recordingMbid,
}) {
  return YouTubeVideo(
    id: id,
    title: title,
    rawTitle: title,
    channelTitle: channel,
    rawChannelTitle: channel,
    canonicalArtist: canonicalArtist,
    albumName: album,
    thumbnailUrl: '',
    duration: duration,
    viewCount: '${(views ?? 0) ~/ 1000}K views',
    rawViewCount: views,
    recordingMbid: recordingMbid,
  );
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    tempDir = await Directory.systemTemp.createTemp('miee_ver_lang_test_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.artworkCache);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('RecordingVersionInfo & YouTubeVideo -> Track propagation', () {
    test('detects version categories conservatively without guessing Original',
        () {
      final plain = RecordingVersionInfo.fromMetadata(
        title: 'Horizon Song',
        channelTitle: 'Artist One',
      );
      expect(plain.versionType, RecordingVersionType.none);
      expect(plain.versionLabel, isNull);
      expect(plain.languageCertainty, LanguageCertainty.unknown);
      expect(plain.expectedLanguage, isNull);

      final acoustic = RecordingVersionInfo.fromMetadata(
        title: 'Horizon Song (Acoustic)',
        channelTitle: 'Artist One',
      );
      expect(acoustic.versionType, RecordingVersionType.acoustic);
      expect(acoustic.versionLabel, 'Acoustic');

      final unplugged = RecordingVersionInfo.fromMetadata(
        title: 'Horizon Song - Unplugged Version',
        channelTitle: 'Artist One',
      );
      expect(unplugged.versionType, RecordingVersionType.unplugged);
      expect(unplugged.versionLabel, 'Unplugged');

      final live = RecordingVersionInfo.fromMetadata(
        title: 'Horizon Song (Live at Chennai)',
        channelTitle: 'Artist One',
      );
      expect(live.versionType, RecordingVersionType.live);
      expect(live.versionLabel, 'Live');

      final cover = RecordingVersionInfo.fromMetadata(
        title: 'Horizon Song (Cover)',
        channelTitle: 'Singer Two',
      );
      expect(cover.versionType, RecordingVersionType.cover);
      expect(cover.versionLabel, 'Cover');
    });

    test(
        'YouTubeVideo.toTrack preserves version, language certainty, and raw metadata',
        () {
      final yt = _video(
        id: 'abcdefghijk',
        title: 'Ocean Breeze (Telugu) [Acoustic]',
        channel: 'Label Records',
        canonicalArtist: 'Composer X',
        album: 'Ocean Breeze (Telugu OST)',
        recordingMbid: 'mbid-123',
      );

      final track = yt.toTrack();
      expect(track.sourceId, 'abcdefghijk');
      expect(track.rawTitle, 'Ocean Breeze (Telugu) [Acoustic]');
      expect(track.albumName, 'Ocean Breeze (Telugu OST)');
      expect(track.recordingMbid, 'mbid-123');
      expect(track.expectedLanguage, 'Telugu');
      expect(track.languageCertainty, LanguageCertainty.known);
      expect(track.versionType, RecordingVersionType.acoustic);
      expect(track.versionLabel, 'Acoustic');
    });
  });

  group('SearchDeduplicator — Two-stage identity vs variant preservation', () {
    test('preserves Tamil, Telugu, and Hindi versions of the same title', () {
      final candidates = [
        _video(
            id: 'aaaaaaaaaaa',
            title: 'Dawn Song (Tamil)',
            channel: 'Label Official',
            duration: '3:30'),
        _video(
            id: 'bbbbbbbbbbb',
            title: 'Dawn Song (Telugu)',
            channel: 'Label Official',
            duration: '3:31'),
        _video(
            id: 'ccccccccccc',
            title: 'Dawn Song (Hindi)',
            channel: 'Label Official',
            duration: '3:29'),
      ];

      final deduped =
          SearchDeduplicator.deduplicateAndRank(candidates, query: 'Dawn Song');
      expect(deduped.length, 3);
    });

    test(
        'merges duplicate official uploads with different featured-artist credit formatting',
        () {
      final candidates = [
        _video(
          id: 'ddddddddddd',
          title: 'Starlight',
          channel: 'Artist Alpha',
          canonicalArtist: 'Artist Alpha',
          duration: '3:40',
          views: 500000,
        ),
        _video(
          id: 'eeeeeeeeeee',
          title: 'Starlight (Official Audio)',
          channel: 'Artist Alpha, Guest Beta',
          canonicalArtist: 'Artist Alpha, Guest Beta',
          duration: '3:42',
          views: 250000,
        ),
        _video(
          id: 'fffffffffff',
          title: 'Starlight',
          channel: 'Artist Alpha feat. Guest Beta',
          canonicalArtist: 'Artist Alpha feat. Guest Beta',
          duration: '3:41',
          views: 100000,
        ),
      ];

      final deduped =
          SearchDeduplicator.deduplicateAndRank(candidates, query: 'Starlight');
      expect(deduped.length, 1);
    });

    test(
        'keeps Original, Cover, Acoustic, Unplugged, and Live recordings separate',
        () {
      final candidates = [
        _video(
            id: '11111111111',
            title: 'Echoes (Original Version)',
            channel: 'Band One',
            duration: '4:00'),
        _video(
            id: '22222222222',
            title: 'Echoes (Cover)',
            channel: 'Fan Singer',
            duration: '4:00'),
        _video(
            id: '33333333333',
            title: 'Echoes (Acoustic)',
            channel: 'Band One',
            duration: '4:00'),
        _video(
            id: '44444444444',
            title: 'Echoes (Unplugged)',
            channel: 'Band One',
            duration: '4:00'),
        _video(
            id: '55555555555',
            title: 'Echoes (Live at Arena)',
            channel: 'Band One',
            duration: '4:00'),
      ];

      final deduped =
          SearchDeduplicator.deduplicateAndRank(candidates, query: 'Echoes');
      expect(deduped.length, 5);
    });

    test(
        'does not merge distinct recordings merely because durations are similar',
        () {
      final a = _video(
          id: '66666666666',
          title: 'Monsoon',
          channel: 'Composer One',
          duration: '3:30');
      final b = _video(
          id: '77777777777',
          title: 'Monsoon',
          channel: 'Composer Two',
          duration: '3:32');

      expect(SearchDeduplicator.isSameCanonicalSong(a, b), isFalse);
    });
  });

  group('LyricsRepository — Language resolution & recording-specific cache key',
      () {
    test(
        'does not infer Tamil expected language from a Tamil-associated artist',
        () {
      const trackWithoutTag = Track(
        id: 'youtube_zzzzzzzzzzz',
        title: 'Summer Rain',
        artist: 'Anirudh Ravichander',
        imageUrl: '',
        duration: '3:30',
        sourceProvider: 'youtube',
        sourceId: 'zzzzzzzzzzz',
      );

      expect(
        LrclibLyricsRepository.resolveExpectedRecordingLanguage(
            trackWithoutTag),
        isNull,
      );
    });

    test(
        'resolves Telugu from track/album metadata even when artist is Tamil-associated',
        () {
      const teluguTrack = Track(
        id: 'youtube_yyyyyyyyyyy',
        title: 'Summer Rain',
        rawTitle: 'Summer Rain (Telugu)',
        artist: 'Anirudh Ravichander',
        imageUrl: '',
        duration: '3:30',
        sourceProvider: 'youtube',
        sourceId: 'yyyyyyyyyyy',
      );

      expect(
        LrclibLyricsRepository.resolveExpectedRecordingLanguage(teluguTrack),
        'Telugu',
      );
    });

    test('returns null on conflicting track vs album language tags', () {
      const conflicting = Track(
        id: 'youtube_xxxxxxxxxxx',
        title: 'Summer Rain (Tamil)',
        albumName: 'Summer Rain (Telugu OST)',
        artist: 'Composer A',
        imageUrl: '',
        duration: '3:30',
        sourceProvider: 'youtube',
        sourceId: 'xxxxxxxxxxx',
      );

      expect(
        LrclibLyricsRepository.resolveExpectedRecordingLanguage(conflicting),
        isNull,
      );
    });

    test(
        'produces distinct cache keys for different YouTube video IDs and languages',
        () {
      final repo = LrclibLyricsRepository();
      const tamilTrack = Track(
        id: 'youtube_vidtamil0001',
        title: 'Moonlight',
        artist: 'Artist A',
        imageUrl: '',
        duration: '3:30',
        sourceProvider: 'youtube',
        sourceId: 'vidtamil0001',
        expectedLanguage: 'Tamil',
        languageCertainty: LanguageCertainty.known,
      );
      const teluguTrack = Track(
        id: 'youtube_vidtelugu001',
        title: 'Moonlight',
        artist: 'Artist A',
        imageUrl: '',
        duration: '3:30',
        sourceProvider: 'youtube',
        sourceId: 'vidtelugu001',
        expectedLanguage: 'Telugu',
        languageCertainty: LanguageCertainty.known,
      );

      expect(
        repo.buildCacheKey(tamilTrack),
        isNot(equals(repo.buildCacheKey(teluguTrack))),
      );
    });
  });

  group('PlaybackSourceResolver — Language corroboration & uncertainty', () {
    test(
        'rejects contradictory language candidates and marks uncorroborated fallback as unknown',
        () async {
      final repo = _StubYouTubeRepository([
        _video(
          id: 'tamilvid001',
          title: 'River Song (Tamil)',
          channel: 'Artist X',
          duration: '3:30',
        ),
        _video(
          id: 'unknwnvid01',
          title: 'River Song - Official Audio',
          channel: 'Artist X',
          duration: '3:30',
        ),
      ]);
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final resolved = await resolver.resolveCandidate(
        title: 'River Song',
        artist: 'Artist X',
        durationStr: '3:30',
        expectedLanguage: 'Telugu',
      );

      expect(resolved, isNotNull);
      expect(resolved!.id, 'unknwnvid01');
      // Must NOT silently promote uncorroborated fallback to a confirmed Telugu match
      expect(resolved.languageCertainty, LanguageCertainty.unknown);
      expect(resolved.expectedLanguage, isNull);
    });

    test(
        'confirms expected language when candidate has positive language corroboration',
        () async {
      final repo = _StubYouTubeRepository([
        _video(
          id: 'teluguvid01',
          title: 'River Song (Telugu)',
          channel: 'Artist X',
          duration: '3:30',
        ),
      ]);
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final resolved = await resolver.resolveCandidate(
        title: 'River Song',
        artist: 'Artist X',
        durationStr: '3:30',
        expectedLanguage: 'Telugu',
      );

      expect(resolved, isNotNull);
      expect(resolved!.id, 'teluguvid01');
      expect(resolved.languageCertainty, LanguageCertainty.known);
      expect(resolved.expectedLanguage, 'Telugu');
    });
  });

  group('YouTubeResultTile — Truthful language & version badges', () {
    testWidgets(
        'renders known language and version chip, omits unknown language',
        (tester) async {
      final knownAcoustic = _video(
        id: 'tilevid00001',
        title: 'Twilight (Telugu) [Acoustic]',
        channel: 'Studio Channel',
      );
      final unknownPlain = _video(
        id: 'tilevid00002',
        title: 'Twilight',
        channel: 'Anirudh Ravichander',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith((_) => _FakePlayerController()),
          ],
          child: MaterialApp(
            theme: AppTheme.theme,
            home: Scaffold(
              body: ListView(
                children: [
                  YouTubeResultTile(video: knownAcoustic),
                  YouTubeResultTile(video: unknownPlain),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Telugu'), findsOneWidget);
      expect(find.text('Acoustic'), findsOneWidget);
      expect(find.text('Tamil'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
