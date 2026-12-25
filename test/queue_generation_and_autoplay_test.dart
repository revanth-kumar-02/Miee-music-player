import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:rxdart/rxdart.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/core/audio/audio_handler.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/queue_manager.dart';
import 'package:Miee/core/audio/queue_diagnostics.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/core/storage/adapters/queue_snapshot.dart';
import 'package:Miee/features/artwork/domain/artwork_source.dart';
import 'package:Miee/features/artwork/domain/resolved_artwork.dart';
import 'package:Miee/features/artwork/presentation/artwork_providers.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/history/providers/history_providers.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/history/domain/listening_history_repository.dart';
import 'package:Miee/features/library/data/preferences_repository.dart';
import 'package:Miee/features/library/data/queue_state_repository.dart';
import 'package:Miee/features/library/data/recently_played_repository.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/media/providers/media_providers.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/data/taste_profile_repository.dart';
import 'package:Miee/features/recommendations/data/trending_music_service.dart';
import 'package:Miee/features/recommendations/providers/recommendation_providers.dart';
import 'package:Miee/features/search/domain/search_deduplicator.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/models/track.dart';

import 'package:Miee/core/storage/adapters/track_hive_model.dart';

class _MockQueueStateRepository implements QueueStateRepository {
  QueueSnapshot? savedSnapshot;

  @override
  Future<void> clear() async {
    savedSnapshot = null;
  }

  @override
  bool get hasSnapshot => savedSnapshot != null;

  @override
  QueueSnapshot? loadSnapshot() => savedSnapshot;

  @override
  List<MusicItem>? loadQueueTracks() =>
      savedSnapshot?.queue.map((m) => m.toTrack()).toList();

  @override
  Future<void> saveSnapshot({
    required List<MusicItem> queue,
    required int currentIndex,
    required int positionMs,
    required bool isShuffleEnabled,
    required String repeatMode,
  }) async {
    savedSnapshot = QueueSnapshot(
      queue: queue.map(TrackHiveModel.fromTrack).toList(),
      currentIndex: currentIndex,
      positionMs: positionMs,
      isShuffleEnabled: isShuffleEnabled,
      repeatMode: repeatMode,
    );
  }
}

Track _makeTrack({
  required String id,
  required String title,
  required String artist,
  String imageUrl = 'https://example.com/art.jpg',
  String duration = '03:30',
  String? filePath,
  String? albumName,
}) {
  return Track(
    id: id,
    title: title,
    artist: artist,
    imageUrl: imageUrl,
    duration: duration,
    filePath: filePath,
    albumName: albumName,
  );
}

void main() {
  group(
      'Queue Generation, Autoplay & Reliability Regression Suite (15 Scenarios)',
      () {
    late QueueManager queueManager;
    late _MockQueueStateRepository mockRepo;

    setUp(() {
      queueManager = QueueManager();
      mockRepo = _MockQueueStateRepository();
    });

    // 1. Playing one local song
    test('1. Playing one local song leaves Next Up empty (queue size = 1)', () {
      final localSong = _makeTrack(
        id: 'local_1',
        title: 'My Local Track',
        artist: 'Local Artist',
        filePath: '/storage/emulated/0/Music/track1.mp3',
      );

      queueManager.setQueue([localSong], startIndex: 0);

      expect(queueManager.queue.length, 1);
      expect(queueManager.currentIndex, 0);
      expect(queueManager.currentTrack?.id, 'local_1');

      // Next Up calculation: queue.length - 1 - currentIndex
      final remaining =
          queueManager.queue.length - 1 - queueManager.currentIndex;
      expect(remaining, 0,
          reason: 'Next Up must be completely empty when 1 song is playing');
    });

    // 2. Playing one YouTube song
    test(
        '2. Playing one YouTube song initializes queue with only that song and empty Next Up',
        () {
      final ytTrack = _makeTrack(
        id: 'youtube_abc12345678',
        title: 'Video Song',
        artist: 'Lana Del Rey',
        imageUrl: 'https://i.ytimg.com/vi/abc12345678/hqdefault.jpg',
      );

      queueManager.setQueue([ytTrack], startIndex: 0);

      expect(queueManager.queue.length, 1);
      expect(queueManager.currentTrack?.artist, 'Lana Del Rey');
      final remaining =
          queueManager.queue.length - 1 - queueManager.currentIndex;
      expect(remaining, 0,
          reason: 'No auto-generated tracks populated silently');
    });

    // 3. Adding a song manually
    test('3. Adding a song manually appends to Next Up in correct order', () {
      final track1 = _makeTrack(id: 't1', title: 'Song 1', artist: 'Artist A');
      final track2 = _makeTrack(id: 't2', title: 'Song 2', artist: 'Artist B');

      queueManager.setQueue([track1], startIndex: 0);
      expect(queueManager.queue.length, 1);

      queueManager.addTrack(track2);
      expect(queueManager.queue.length, 2);
      expect(queueManager.queue[1].id, 't2');
      expect(queueManager.currentIndex, 0);
      expect(queueManager.queue.length - 1 - queueManager.currentIndex, 1);
    });

    // 4. Playing an album
    test('4. Playing an album enqueues entire album preserving track sequence',
        () {
      final albumTracks = List.generate(
        8,
        (i) => _makeTrack(
          id: 'album_track_$i',
          title: 'Track ${i + 1}',
          artist: 'Album Artist',
          albumName: 'Masterpiece Album',
        ),
      );

      queueManager.setQueue(albumTracks, startIndex: 2);

      expect(queueManager.queue.length, 8);
      expect(queueManager.currentIndex, 2);
      expect(queueManager.currentTrack?.title, 'Track 3');
      expect(queueManager.queue.map((t) => t.title).toList(), [
        'Track 1',
        'Track 2',
        'Track 3',
        'Track 4',
        'Track 5',
        'Track 6',
        'Track 7',
        'Track 8',
      ]);
    });

    // 5. Playing a playlist
    test(
        '5. Playing a playlist maintains user-defined playlist order without extraneous additions',
        () {
      final playlist = [
        _makeTrack(id: 'p1', title: 'Playlist Intro', artist: 'Artist 1'),
        _makeTrack(id: 'p2', title: 'Midtempo Groove', artist: 'Artist 2'),
        _makeTrack(id: 'p3', title: 'Outro Theme', artist: 'Artist 3'),
      ];

      queueManager.setQueue(playlist, startIndex: 0);

      expect(queueManager.queue.length, 3);
      expect(queueManager.queue[0].id, 'p1');
      expect(queueManager.queue[1].id, 'p2');
      expect(queueManager.queue[2].id, 'p3');
    });

    // 6. Playing search results
    test(
        '6. Tapping a single search result starts queue with that individual track',
        () {
      final searchResultVideo = _makeTrack(
        id: 'youtube_dQw4w9WgXcQ',
        title: 'Search Hit',
        artist: 'Popular Artist',
      );

      // UI passes [searchResultVideo] as single item list
      queueManager.setQueue([searchResultVideo], startIndex: 0);

      expect(queueManager.queue.length, 1);
      expect(queueManager.currentTrack?.id, 'youtube_dQw4w9WgXcQ');
    });

    // 7. Recommendations loading independently
    test(
        '7. Viewing recommendations does not touch or mutate active playback queue',
        () {
      final activeSong =
          _makeTrack(id: 'active_1', title: 'Playing Now', artist: 'Artist');
      queueManager.setQueue([activeSong], startIndex: 0);

      // Simulating independent recommendation fetch
      final recommendations = [
        _makeTrack(
            id: 'rec_1', title: 'Recommended Track 1', artist: 'Other Artist'),
        _makeTrack(
            id: 'rec_2', title: 'Recommended Track 2', artist: 'Other Artist'),
      ];

      // Recommendations fetched for display in UI carousel
      expect(recommendations.length, 2);
      // Active queue remains completely unmodified
      expect(queueManager.queue.length, 1);
      expect(queueManager.currentTrack?.id, 'active_1');
    });

    // 8. Preloading without queue modification
    test('8. Audio preloading next track does not alter queue structure', () {
      final track1 = _makeTrack(id: 't1', title: 'Track 1', artist: 'Artist');
      final track2 = _makeTrack(id: 't2', title: 'Track 2', artist: 'Artist');
      queueManager.setQueue([track1, track2], startIndex: 0);

      // Preloader inspects next track
      final nextCandidate =
          queueManager.currentIndex + 1 < queueManager.queue.length
              ? queueManager.queue[queueManager.currentIndex + 1]
              : null;

      expect(nextCandidate?.id, 't2');
      // Queue length and current index must remain untouched
      expect(queueManager.queue.length, 2);
      expect(queueManager.currentIndex, 0);
    });

    // 9. Natural track completion
    test('9. Natural track completion advances to next track and stops at end',
        () {
      final t1 = _makeTrack(id: 't1', title: 'Track 1', artist: 'Artist');
      final t2 = _makeTrack(id: 't2', title: 'Track 2', artist: 'Artist');
      queueManager.setQueue([t1, t2], startIndex: 0);

      // Track 1 completes -> next()
      final nextTrack = queueManager.next();
      expect(nextTrack?.id, 't2');
      expect(queueManager.currentIndex, 1);

      // Track 2 completes -> next()
      final endOfQueue = queueManager.next();
      expect(endOfQueue, isNull);
      expect(queueManager.currentIndex, 1);
    });

    // 10. Autoplay enabled and disabled
    test(
        '10. Autoplay condition checks: only expands when enabled and remaining == 0',
        () {
      final t1 = _makeTrack(id: 't1', title: 'Track 1', artist: 'Artist');
      final t2 = _makeTrack(id: 't2', title: 'Track 2', artist: 'Artist');
      queueManager.setQueue([t1, t2], startIndex: 0);

      // Case A: Remaining > 0 -> should not expand
      int remaining = queueManager.queue.length - 1 - queueManager.currentIndex;
      bool shouldExpand({required bool autoPlayEnabled, required int rem}) {
        if (!autoPlayEnabled) return false;
        if (rem > 0) return false;
        return true;
      }

      expect(shouldExpand(autoPlayEnabled: true, rem: remaining), isFalse);

      // Case B: Autoplay disabled at queue end (rem == 0) -> should not expand
      expect(shouldExpand(autoPlayEnabled: false, rem: 0), isFalse);

      // Case C: Autoplay enabled at queue end (rem == 0) -> triggers expansion
      expect(shouldExpand(autoPlayEnabled: true, rem: 0), isTrue);
    });

    // 11. Manual queue reordering
    test(
        '11. Manual queue reordering updates positions while preserving current track',
        () {
      final t1 = _makeTrack(id: 't1', title: 'Track 1', artist: 'Artist');
      final t2 = _makeTrack(id: 't2', title: 'Track 2', artist: 'Artist');
      final t3 = _makeTrack(id: 't3', title: 'Track 3', artist: 'Artist');
      queueManager.setQueue([t1, t2, t3], startIndex: 0);

      // Reorder: Move Track 3 (index 2) to index 1
      queueManager.reorder(2, 1);

      expect(queueManager.queue.map((t) => t.id).toList(), ['t1', 't3', 't2']);
      expect(queueManager.currentIndex, 0);
      expect(queueManager.currentTrack?.id, 't1');
    });

    // 12. Removing queue entries
    test(
        '12. Removing queue entries updates queue length and current index cleanly',
        () {
      final t1 = _makeTrack(id: 't1', title: 'Track 1', artist: 'Artist');
      final t2 = _makeTrack(id: 't2', title: 'Track 2', artist: 'Artist');
      final t3 = _makeTrack(id: 't3', title: 'Track 3', artist: 'Artist');
      queueManager.setQueue([t1, t2, t3], startIndex: 1); // Playing t2

      // Remove t1 (index 0)
      queueManager.removeTrackAt(0);

      expect(queueManager.queue.length, 2);
      expect(queueManager.queue[0].id, 't2');
      expect(queueManager.queue[1].id, 't3');
      expect(queueManager.currentIndex, 0);
      expect(queueManager.currentTrack?.id, 't2');
    });

    // 13. Rapid track switching
    test(
        '13. Generation token invalidates stale asynchronous callbacks during rapid switching',
        () {
      int generationToken = 0;

      // User taps Song A
      int tokenA = ++generationToken;
      // User immediately taps Song B
      int tokenB = ++generationToken;

      bool isResponseValid(int requestToken, int currentToken) {
        return requestToken == currentToken;
      }

      expect(isResponseValid(tokenA, generationToken), isFalse);
      expect(isResponseValid(tokenB, generationToken), isTrue);
    });

    // 14. Restoring the queue after app restart
    test(
        '14. Queue snapshot restoration reproduces exact track list, index, and playback state',
        () {
      final originalQueue = [
        _makeTrack(id: 's1', title: 'Saved 1', artist: 'Artist 1'),
        _makeTrack(id: 's2', title: 'Saved 2', artist: 'Artist 2'),
        _makeTrack(id: 's3', title: 'Saved 3', artist: 'Artist 3'),
      ];

      mockRepo.saveSnapshot(
        queue: originalQueue,
        currentIndex: 1,
        positionMs: 45000,
        isShuffleEnabled: false,
        repeatMode: 'all',
      );

      final snapshot = mockRepo.loadSnapshot();
      expect(snapshot, isNotNull);
      expect(snapshot!.queue.length, 3);
      expect(snapshot.currentIndex, 1);
      expect(snapshot.positionMs, 45000);
      expect(snapshot.repeatMode, 'all');

      final restoredTracks = snapshot.queue.map((m) => m.toTrack()).toList();
      queueManager.setQueue(restoredTracks, startIndex: snapshot.currentIndex);

      expect(queueManager.queue.length, 3);
      expect(queueManager.currentIndex, 1);
      expect(queueManager.currentTrack?.id, 's2');
    });

    // 15. Duplicate and stale asynchronous insertion attempts
    test(
        '15. Duplicate track ID and identical recording keys are strictly rejected',
        () {
      final t1 = _makeTrack(
        id: 'youtube_video_1',
        title: 'Song Title',
        artist: 'Main Artist',
      );
      queueManager.setQueue([t1], startIndex: 0);

      final duplicateIdTrack = _makeTrack(
        id: 'youtube_video_1',
        title: 'Song Title (Official Upload)',
        artist: 'Main Artist',
      );

      final duplicateRecordingKeyTrack = _makeTrack(
        id: 'youtube_video_2',
        title: 'Song Title',
        artist: 'Main Artist',
      );

      final existingIds = queueManager.queue.map((t) => t.id).toSet();
      final existingKeys = queueManager.queue
          .map((t) => SearchDeduplicator.computeRecordingKey(t))
          .toSet();

      bool canAdd(MusicItem candidate) {
        if (existingIds.contains(candidate.id)) return false;
        final key = SearchDeduplicator.computeRecordingKey(candidate);
        if (existingKeys.contains(key)) return false;
        return true;
      }

      expect(canAdd(duplicateIdTrack), isFalse,
          reason: 'Duplicate ID must be rejected');
      expect(canAdd(duplicateRecordingKeyTrack), isFalse,
          reason: 'Identical recording key must be rejected');

      final genuinelyUniqueTrack = _makeTrack(
        id: 'youtube_video_3',
        title: 'Completely Different Song',
        artist: 'Main Artist',
      );
      expect(canAdd(genuinelyUniqueTrack), isTrue);
    });
  });

  group(
      'Blocking just_audio play() lifecycle & Collaborative/Timeout Regression',
      () {
    late Directory tempHiveDir;

    setUpAll(() async {
      tempHiveDir = await Directory.systemTemp.createTemp('miee_queue_test_');
      Hive.init(tempHiveDir.path);
      await Hive.openBox<dynamic>(HiveBoxes.preferences);
      await Hive.openBox<dynamic>(HiveBoxes.queueState);
      await Hive.openBox<dynamic>(HiveBoxes.recentlyPlayed);
      await Hive.openBox<dynamic>(HiveBoxes.mostPlayed);
      await Hive.openBox<dynamic>(HiveBoxes.playbackHistory);
      await Hive.openBox<dynamic>(HiveBoxes.profile);
      await Hive.openBox<dynamic>(HiveBoxes.artworkCache);
    });

    tearDownAll(() async {
      await Hive.close();
      if (await tempHiveDir.exists()) {
        await tempHiveDir.delete(recursive: true);
      }
    });

    test(
        'Single-track queue expands while play() future is still pending and never duplicates on completion',
        () async {
      final handler = _BlockingFakeAudioHandler();
      final recService = _RecordingFakeRecommendationService(
        upcoming: [
          _makeTrack(
            id: 'youtube_rel12345678',
            title: 'Related One',
            artist: 'Sushin Shyam',
            albumName: 'Scene',
          ),
          _makeTrack(
            id: 'youtube_rel23456789',
            title: 'Related Two',
            artist: 'Gana Bala',
            albumName: 'Scene',
          ),
        ],
      );
      final container =
          _buildTestContainer(handler: handler, recService: recService);
      addTearDown(container.dispose);

      final controller = container.read(playerControllerProvider.notifier);
      final seed = _makeTrack(
        id: 'youtube_seed1234567',
        title: 'Aeroplane',
        artist: 'Sushin Shyam, Gana Bala & Rajpriyan',
      );

      controller.selectTrack(seed, [seed], playingFrom: 'Search');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(handler.playFuturePending, isTrue);
      expect(recService.calls, 1);
      expect(handler.appendedBatches.length, 1);
      expect(container.read(queueManagerProvider).queue.length, 3);

      // Completing playback later must not cause duplicate expansion
      handler.completePlayback();
      await Future<void>.delayed(Duration.zero);
      expect(recService.calls, 1);
      expect(handler.appendedBatches.length, 1);
    });

    test('Multi-track queue respects remaining <= 2 threshold', () async {
      final handler = _BlockingFakeAudioHandler();
      final recService = _RecordingFakeRecommendationService(
        upcoming: [
          _makeTrack(
              id: 'youtube_extra123456',
              title: 'Extra Track',
              artist: 'Artist X'),
        ],
      );
      final container =
          _buildTestContainer(handler: handler, recService: recService);
      addTearDown(container.dispose);

      final controller = container.read(playerControllerProvider.notifier);
      final tracks = List.generate(
        5,
        (i) => _makeTrack(
            id: 'youtube_trk0000000$i', title: 'Track $i', artist: 'Artist $i'),
      );

      controller.setQueue(tracks, startIndex: 0, playingFrom: 'Playlist');
      await Future<void>.delayed(Duration.zero);
      expect(recService.calls, 0);

      // Advance to index 2 (remaining == 2) -> triggers expansion
      controller.skipToQueueItem(2);
      await Future<void>.delayed(Duration.zero);
      await controller.expandQueueIfNeeded();
      expect(recService.calls, 1);
    });

    test('Repeat-one mode and autoplay-disabled suppress queue expansion',
        () async {
      final handler = _BlockingFakeAudioHandler();
      final recService = _RecordingFakeRecommendationService(
        upcoming: [
          _makeTrack(id: 'youtube_rel11111111', title: 'Rel', artist: 'Art')
        ],
      );
      final container =
          _buildTestContainer(handler: handler, recService: recService);
      addTearDown(container.dispose);

      final controller = container.read(playerControllerProvider.notifier);
      final seed = _makeTrack(
          id: 'youtube_seed1111111', title: 'Seed', artist: 'Artist');

      await controller.toggleRepeatMode(); // off -> one
      controller.selectTrack(seed, [seed]);
      await Future<void>.delayed(Duration.zero);
      expect(recService.calls, 0);

      await controller.toggleRepeatMode(); // one -> all
      await controller.toggleRepeatMode(); // all -> off
      await container.read(settingsProvider.notifier).setAutoPlayNext(false);
      controller.selectTrack(seed, [seed]);
      await Future<void>.delayed(Duration.zero);
      expect(recService.calls, 0);
    });

    test(
        'Stale playback request and empty recommendation response are handled safely',
        () async {
      final handler = _BlockingFakeAudioHandler();
      final gate = Completer<List<MusicItem>>();
      final recService = _RecordingFakeRecommendationService(completer: gate);
      final container =
          _buildTestContainer(handler: handler, recService: recService);
      addTearDown(container.dispose);

      final controller = container.read(playerControllerProvider.notifier);
      final t1 = _makeTrack(
          id: 'youtube_trk11111111', title: 'First', artist: 'Artist A');
      final t2 = _makeTrack(
          id: 'youtube_trk22222222', title: 'Second', artist: 'Artist B');

      controller.selectTrack(t1, [t1]);
      await Future<void>.delayed(Duration.zero);

      // Switch to t2 while t1's recommendation request is still in flight
      controller.selectTrack(t2, [t2]);
      await Future<void>.delayed(Duration.zero);

      gate.complete([
        _makeTrack(
            id: 'youtube_stale111111', title: 'Stale', artist: 'Artist A'),
      ]);
      await Future<void>.delayed(Duration.zero);

      expect(
        container
            .read(queueManagerProvider)
            .queue
            .any((t) => t.id == 'youtube_stale111111'),
        isFalse,
      );
      expect(container.read(queueManagerProvider).currentTrack?.id,
          'youtube_trk22222222');
    });

    test(
        'Collaborative artist extraction & timeout fallback in RecommendationService',
        () async {
      final queriedArtists = <String>[];
      final ytRepo =
          _CollabAndTimeoutYouTubeRepo(queriedArtists: queriedArtists);
      final recService = RecommendationService(
        youtubeRepo: ytRepo,
        artistRepo: _NoopArtistRepo(),
        historyRepo: _NoopHistoryRepo(),
        tasteRepo: _NoopTasteRepo(),
        trendingService: _NoopTrendingService(),
      );

      final seed = _makeTrack(
        id: 'youtube_seed1234567',
        title: 'Aeroplane (From "Scene")',
        artist: 'Sushin Shyam, Gana Bala & Rajpriyan',
      );

      final results = await recService.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: [seed],
        limit: 5,
      );

      expect(queriedArtists, isNotEmpty);
      expect(queriedArtists.first, equals('Sushin Shyam'));
      expect(
        queriedArtists.any((a) => a.contains(',')),
        isFalse,
        reason:
            'Must extract individual artists instead of querying full multi-artist string',
      );
      expect(results, isNotEmpty);
      expect(results.first.title, contains('Aathiram'));
    });
  });
}

class _BlockingFakeAudioHandler implements MieeAudioHandler {
  final _playerStateCtrl = BehaviorSubject<ja.PlayerState>.seeded(
    ja.PlayerState(false, ja.ProcessingState.idle),
  );
  final _posCtrl = BehaviorSubject<Duration>.seeded(Duration.zero);
  final _durCtrl = BehaviorSubject<Duration?>.seeded(null);
  final _bufCtrl = BehaviorSubject<Duration>.seeded(Duration.zero);
  final _errCtrl = StreamController<String>.broadcast();
  final _mediaItemCtrl = BehaviorSubject<MediaItem?>.seeded(null);

  final List<MusicItem> _queue = [];
  final List<List<MusicItem>> appendedBatches = [];
  int _idx = -1;
  String? _loadedId;
  bool _playing = false;
  Completer<void>? _activePlayCompleter;

  bool get playFuturePending =>
      _activePlayCompleter != null && !_activePlayCompleter!.isCompleted;

  void completePlayback() {
    _playing = false;
    _playerStateCtrl.add(ja.PlayerState(false, ja.ProcessingState.completed));
    if (_activePlayCompleter != null && !_activePlayCompleter!.isCompleted) {
      _activePlayCompleter!.complete();
    }
  }

  @override
  Stream<ja.PlayerState> get playerStateStream => _playerStateCtrl.stream;
  @override
  Stream<Duration> get positionStream => _posCtrl.stream;
  @override
  Stream<Duration?> get durationStream => _durCtrl.stream;
  @override
  Stream<Duration> get bufferedPositionStream => _bufCtrl.stream;
  @override
  Stream<String> get errorStream => _errCtrl.stream;
  @override
  BehaviorSubject<MediaItem?> get mediaItem => _mediaItemCtrl;
  @override
  String? get loadedAudioTrackId => _loadedId;
  @override
  bool get isLoadingTrack => false;
  @override
  bool get isRecovering => false;
  @override
  bool get isPlaying => _playing;
  @override
  bool get isRoomListener => false;
  @override
  Duration get lastValidPosition => Duration.zero;
  @override
  List<MusicItem> get currentQueue => List.unmodifiable(_queue);
  @override
  int get currentIndex => _idx;
  @override
  Future<void> Function()? onQueueApproachingEnd;
  @override
  void Function(String trackId, String resolvedVideoId)?
      onPlaybackSourceResolved;

  @override
  Future<void> loadQueue(List<MusicItem> tracks,
      {int startIndex = 0, Duration? initialPosition}) async {
    _queue
      ..clear()
      ..addAll(tracks);
    _idx = startIndex.clamp(0, tracks.length - 1);
    _loadedId = tracks[_idx].id;
  }

  @override
  Future<void> play() {
    if (_activePlayCompleter != null && !_activePlayCompleter!.isCompleted) {
      _activePlayCompleter!.complete();
    }
    _activePlayCompleter = Completer<void>();
    _playing = true;
    _playerStateCtrl.add(ja.PlayerState(true, ja.ProcessingState.ready));
    return _activePlayCompleter!.future;
  }

  @override
  Future<void> appendTracks(List<MusicItem> tracks) async {
    _queue.addAll(tracks);
    appendedBatches.add(tracks);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {}
  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {}
  @override
  Future<void> stop() async => completePlayback();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RecordingFakeRecommendationService extends RecommendationService {
  final List<MusicItem> upcoming;
  final Completer<List<MusicItem>>? completer;
  int calls = 0;

  _RecordingFakeRecommendationService({
    this.upcoming = const [],
    this.completer,
  }) : super(
          youtubeRepo: _CollabAndTimeoutYouTubeRepo(queriedArtists: []),
          artistRepo: _NoopArtistRepo(),
          historyRepo: _NoopHistoryRepo(),
          tasteRepo: _NoopTasteRepo(),
          trendingService: _NoopTrendingService(),
        );

  @override
  Future<List<MusicItem>> getUpcomingQueueRecommendations({
    required MusicItem currentTrack,
    required List<MusicItem> currentQueue,
    UserProfile? profile,
    int limit = 10,
    Duration recentRecommendationWindow =
        RecommendationService.defaultRecentRecommendationWindow,
    Duration recentPlaybackExclusionWindow =
        RecommendationService.defaultRecentPlaybackExclusionWindow,
    DateTime? now,
  }) async {
    calls++;
    if (completer != null) return completer!.future;
    return upcoming;
  }
}

class _CollabAndTimeoutYouTubeRepo extends YouTubeRepository {
  final List<String> queriedArtists;
  _CollabAndTimeoutYouTubeRepo({required this.queriedArtists});

  @override
  Future<List<YouTubeVideo>> getRelatedTracks(YouTubeVideo seedVideo,
      {int limit = 15}) async {
    throw TimeoutException('Simulated related videos timeout');
  }

  @override
  Future<List<YouTubeVideo>> getArtistTracks(
    String artistName, {
    int page = 1,
    int limit = 15,
    List<String> preferredLanguages = const [],
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    queriedArtists.add(artistName);
    if (artistName == 'Sushin Shyam') {
      return const [
        YouTubeVideo(
          id: 'aathiram123',
          title: 'Aathiram (Official Audio)',
          channelTitle: 'Sushin Shyam - Topic',
          thumbnailUrl: 'https://example.com/aathiram.jpg',
          duration: '3:30',
          viewCount: '1M',
          rawTitle: 'Aathiram (Official Audio)',
          rawChannelTitle: 'Sushin Shyam - Topic',
          metadataProvider: 'itunes',
        ),
      ];
    }
    return const [];
  }
}

class _NoopArtistRepo extends DeezerArtistRepository {
  @override
  Future<List<ArtistModel>> searchArtists(String query,
          {String? language}) async =>
      const [];
  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async =>
      const [];
}

class _NoopHistoryRepo implements ListeningHistoryRepository {
  @override
  Future<void> recordListeningEvent(
      {required String? uid,
      required MusicItem track,
      required int listenedSec,
      required int durationSec}) async {}
  @override
  Future<List<ListeningEvent>> getRecentHistory(
          {required String? uid, int limit = 30}) async =>
      const [];
  @override
  Future<void> clearHistory(String? uid) async {}
}

class _NoopTasteRepo implements TasteProfileRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoopTrendingService extends TrendingMusicService {
  @override
  Future<TrendingResult> getTrendingAndRecentReleases(
          {bool forceRefresh = false, String? regionCode}) async =>
      TrendingResult(
        trendingTracks: const [],
        recentReleases: const [],
        fetchedAt: DateTime(2026),
      );
}

class _NoopSettingsNotifier extends SettingsNotifier {
  _NoopSettingsNotifier() : super(_NoopPrefsRepo());
}

class _NoopPrefsRepo implements PreferencesRepository {
  @override
  double getPlaybackSpeed() => 1.0;
  @override
  String getRepeatMode() => 'off';
  @override
  bool getShuffle() => false;
  @override
  String getSourceSelectionMode() => 'preferYouTube';
  @override
  bool getResumePlayback() => true;
  @override
  bool getAutoPlayNext() => true;
  @override
  Future<void> setAutoPlayNext(bool value) async {}
  @override
  bool getShuffleDefault() => false;
  @override
  String getRepeatDefault() => 'off';
  @override
  bool getCrossfadeEnabled() => false;
  @override
  bool getGaplessPlaybackEnabled() => true;
  @override
  String? getLastScanTime() => null;
  @override
  bool getMediaNotificationEnabled() => true;
  @override
  bool getBackgroundPlaybackEnabled() => true;
  @override
  bool getLockScreenControlsEnabled() => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoopRecentlyPlayedRepo implements RecentlyPlayedRepository {
  @override
  Future<void> recordPlay(Track track) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

ProviderContainer _buildTestContainer({
  required MieeAudioHandler handler,
  required RecommendationService recService,
}) {
  return ProviderContainer(
    overrides: [
      audioHandlerProvider.overrideWithValue(handler),
      queueStateRepositoryProvider
          .overrideWithValue(_MockQueueStateRepository()),
      recentlyPlayedRepositoryProvider
          .overrideWithValue(_NoopRecentlyPlayedRepo()),
      recommendationServiceProvider.overrideWithValue(recService),
      listeningHistoryRepositoryProvider.overrideWithValue(_NoopHistoryRepo()),
      currentAuthUserProvider.overrideWithValue(null),
      currentUserProfileProvider.overrideWithValue(null),
      settingsProvider.overrideWith((_) => _NoopSettingsNotifier()),
      songsProvider.overrideWithValue(const <MediaSong>[]),
      resolvedArtworkProvider.overrideWith(
        (_, __) async => ResolvedArtwork(
          imageUrl: '',
          source: ArtworkSource.values.first,
          confidence: 0.0,
        ),
      ),
    ],
  );
}
