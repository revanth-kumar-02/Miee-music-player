import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/queue_manager.dart';
import 'package:Miee/features/artwork/domain/resolved_artwork.dart';
import 'package:Miee/features/artwork/presentation/artwork_providers.dart';
import 'package:Miee/features/queue/presentation/queue_page.dart';
import 'package:Miee/shared/models/track.dart';

class _StubPlayerController extends StateNotifier<PlaybackState>
    implements PlayerController {
  final QueueManager _qm;
  _StubPlayerController(super.state, this._qm);

  @override
  void notifyQueueChanged() {
    state = state.copyWith(
      currentTrack: _qm.currentTrack,
      queueVersion: state.queueVersion + 1,
      queueGenerationStatus: _qm.queue.length > 1
          ? QueueGenerationStatus.ready
          : state.queueGenerationStatus,
    );
  }

  void emit(PlaybackState next) => state = next;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  const seedTrack = Track(
    id: 'youtube_seed1234567',
    title: 'Aathiram',
    artist: 'Sushin Shyam',
    imageUrl: '',
    duration: '3:45',
  );
  const up1 = Track(
    id: 'youtube_up111111111',
    title: 'Upcoming One',
    artist: 'Artist One',
    imageUrl: '',
    duration: '3:30',
  );
  const up2 = Track(
    id: 'youtube_up222222222',
    title: 'Upcoming Two',
    artist: 'Artist Two',
    imageUrl: '',
    duration: '3:50',
  );

  group('First-playback QueuePage visibility & reactivity', () {
    testWidgets(
        'QueuePage shows loading immediately on first playback and renders upcoming tracks without currentTrack change',
        (tester) async {
      final queueManager = QueueManager()..setQueue([seedTrack], startIndex: 0);
      final stub = _StubPlayerController(
        const PlaybackState(
          status: PlaybackStatus.loading,
          currentTrack: seedTrack,
          queueVersion: 1,
          queueGenerationStatus: QueueGenerationStatus.loading,
        ),
        queueManager,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            queueManagerProvider.overrideWithValue(queueManager),
            playerControllerProvider.overrideWith((_) => stub),
            resolvedArtworkProvider.overrideWith(
              (ref, query) async => ResolvedArtwork.neutralFallback(),
            ),
          ],
          child: const MaterialApp(home: QueuePage()),
        ),
      );
      await tester.pump();

      expect(find.text('NOW PLAYING'), findsOneWidget);
      expect(find.text('Aathiram'), findsWidgets);
      expect(find.text('Finding related tracks...'), findsOneWidget);
      expect(find.text('Upcoming One'), findsNothing);

      // Simulate upcoming tracks arriving while seedTrack is STILL playing (no track transition)
      queueManager.addTracks([up1, up2]);
      stub.notifyQueueChanged();
      await tester.pump();

      expect(find.text('Finding related tracks...'), findsNothing);
      expect(find.text('NEXT UP'), findsOneWidget);
      expect(find.text('Upcoming One'), findsOneWidget);
      expect(find.text('Upcoming Two'), findsOneWidget);
    });

    testWidgets(
        'QueuePage reacts immediately to external notifyQueueChanged (e.g. Listening Room sync)',
        (tester) async {
      final queueManager = QueueManager()..setQueue([seedTrack], startIndex: 0);
      final stub = _StubPlayerController(
        const PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: seedTrack,
          queueVersion: 1,
          queueGenerationStatus: QueueGenerationStatus.idle,
        ),
        queueManager,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            queueManagerProvider.overrideWithValue(queueManager),
            playerControllerProvider.overrideWith((_) => stub),
            resolvedArtworkProvider.overrideWith(
              (ref, query) async => ResolvedArtwork.neutralFallback(),
            ),
          ],
          child: const MaterialApp(home: QueuePage()),
        ),
      );
      await tester.pump();

      expect(find.text('Upcoming One'), findsNothing);

      // External queue mutation followed by notifyQueueChanged()
      queueManager.setQueue([seedTrack, up1], startIndex: 0);
      stub.notifyQueueChanged();
      await tester.pump();

      expect(find.text('NEXT UP'), findsOneWidget);
      expect(find.text('Upcoming One'), findsOneWidget);
    });
  });

  group('QueueManager immutability & cache invalidation', () {
    test('queue getter returns a new list reference after every mutation', () {
      final qm = QueueManager()..setQueue([seedTrack], startIndex: 0);
      final q1 = qm.queue;
      qm.addTracks([up1]);
      final q2 = qm.queue;
      expect(identical(q1, q2), isFalse);
      expect(q1.length, 1);
      expect(q2.length, 2);

      qm.insertTrack(1, up2);
      final q3 = qm.queue;
      expect(identical(q2, q3), isFalse);
      expect(q3.map((t) => t.id).toList(), [seedTrack.id, up2.id, up1.id]);

      qm.removeTrackAt(1);
      expect(qm.queue.length, 2);

      qm.clear();
      expect(qm.queue, isEmpty);
      expect(qm.currentIndex, -1);
    });
  });
}
