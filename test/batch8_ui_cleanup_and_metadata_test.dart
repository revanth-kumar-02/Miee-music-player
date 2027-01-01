import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/core/audio/playback_experience_config.dart';
import 'package:Miee/core/audio/playback_state.dart' as pb;
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/queue_manager.dart';
import 'package:Miee/features/queue/presentation/queue_page.dart';
import 'package:Miee/features/recommendations/data/radio_service.dart';
import 'package:Miee/features/recommendations/domain/radio_models.dart';
import 'package:Miee/features/recommendations/providers/radio_providers.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:Miee/shared/utils/display_artist_normalizer.dart';

Track _track({
  required String id,
  required String title,
  required String artist,
}) {
  return Track(
    id: id,
    title: title,
    artist: artist,
    imageUrl: '',
    duration: '3:37',
    sourceProvider: 'youtube',
    sourceId: id,
  );
}

void main() {
  group('Batch 8 — DisplayArtistNormalizer & Non-Destructive Metadata', () {
    test('strips YouTube view counts, upload dates, and trailing ellipses', () {
      expect(
        DisplayArtistNormalizer.normalize(
          'Rio - Series . 99 lakh views . 3 days ago.......',
        ),
        'Rio - Series',
      );
      expect(
        DisplayArtistNormalizer.normalize(
          'Think Music India · 1.2M views · 2 weeks ago',
        ),
        'Think Music India',
      );
      expect(
        DisplayArtistNormalizer.normalize(
          'Sony Music South | 450K views | 1 year ago',
        ),
        'Sony Music South',
      );
    });

    test(
        'strips video descriptor suffixes while preserving multiple & featured artists',
        () {
      expect(
        DisplayArtistNormalizer.normalize('Paal Dabba · OfRo'),
        'Paal Dabba · OfRo',
      );
      expect(
        DisplayArtistNormalizer.normalize('A. R. Rahman · Sadhana Sargam'),
        'A. R. Rahman · Sadhana Sargam',
      );
      expect(
        DisplayArtistNormalizer.normalize('Anirudh feat. Jonita Gandhi'),
        'Anirudh feat. Jonita Gandhi',
      );
      expect(
        DisplayArtistNormalizer.normalize('Dhanush · Official Music Video'),
        'Dhanush',
      );
    });

    test(
        'falls back cleanly to Unknown Artist for empty or pure-noise metadata',
        () {
      expect(DisplayArtistNormalizer.normalize(''), 'Unknown Artist');
      expect(
        DisplayArtistNormalizer.normalize('99 lakh views · 3 days ago...'),
        'Unknown Artist',
      );
    });

    test(
        'preserves raw track.artist and track.title internally while cleaning display getters',
        () {
      final track = _track(
        id: 'beer0000001',
        title: 'Beer Song Tamil (Official Video)',
        artist: 'Paal Dabba · 99 lakh views · 3 days ago...',
      );
      expect(track.displayArtist, 'Paal Dabba');
      expect(track.artist, 'Paal Dabba · 99 lakh views · 3 days ago...');
      expect(track.title, 'Beer Song Tamil (Official Video)');
      expect(
          track.displayTitle.toLowerCase(), isNot(contains('official video')));
    });
  });

  group('Batch 8 — Internal Radio & SmartShufflePlanner Preserved', () {
    test('SmartShufflePlanner still builds blended queue internally', () {
      final q = [
        _track(id: 'a', title: 'Song A', artist: 'Artist A'),
        _track(id: 'b', title: 'Song B', artist: 'Artist B'),
      ];
      final rec = _track(id: 'c', title: 'Song C (Tamil)', artist: 'Artist C');
      final plan = SmartShufflePlanner.build(
        originalQueue: q,
        currentIndex: 0,
        recommendationPool: [rec],
        preferredLanguages: const ['Tamil'],
      );
      expect(plan.insertedCount, 1);
      expect(plan.queue.map((t) => t.id), contains('c'));
    });

    test('RadioService remains functional internally', () async {
      final service = RadioService();
      final seed = _track(
        id: 'seed1234567',
        title: 'Munbe Vaa (Tamil)',
        artist: 'A.R. Rahman',
      );
      final res = await service.generateSongRadio(
        seedTrack: seed,
        candidatePoolOverride: [
          _track(
            id: 'cand1234567',
            title: 'Vaseegara (Tamil)',
            artist: 'Harris Jayaraj',
          ),
        ],
        limit: 5,
      );
      expect(res.tracks, isNotEmpty);
    });
  });

  group('Batch 8 — Queue UI hides Radio Banner & Smart Button', () {
    testWidgets('QueuePage does not render RadioSessionBanner or Smart button',
        (tester) async {
      final queueManager = QueueManager();
      final controller = _FakePlayerController();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith((ref) => controller),
            queueManagerProvider.overrideWith((ref) => queueManager),
            radioSessionProvider.overrideWith(
              (ref) => _ActiveRadioFakeNotifier(ref),
            ),
          ],
          child: const MaterialApp(
            home: QueuePage(),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Playing similar music'), findsNothing);
      expect(find.text('End'), findsNothing);
      expect(find.text('Smart'), findsNothing);
      expect(find.text('Playing Queue'), findsOneWidget);
    });
  });
}

class _FakePlayerController extends StateNotifier<pb.PlaybackState>
    implements PlayerController {
  _FakePlayerController() : super(pb.PlaybackState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ActiveRadioFakeNotifier extends RadioSessionNotifier {
  _ActiveRadioFakeNotifier(Ref ref) : super(ref, RadioService()) {
    state = RadioSessionState(
      status: RadioSessionStatus.active,
      seed: RadioSeed.fromTrack(
        _track(id: 'seed1', title: 'Arjunaru Villu', artist: 'Vidyasagar'),
      ),
    );
  }
}
