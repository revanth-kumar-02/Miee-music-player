import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/queue_manager.dart';
import 'package:Miee/core/storage/adapters/playlist_hive_model.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/artwork/data/artwork_resolver_impl.dart';
import 'package:Miee/features/artwork/domain/artwork_query.dart';
import 'package:Miee/features/artwork/domain/resolved_artwork.dart';
import 'package:Miee/features/artwork/presentation/artwork_providers.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/desktop/presentation/widgets/session_queue_view.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/daily_mix.dart';
import 'package:Miee/features/recommendations/providers/daily_mix_providers.dart';
import 'package:Miee/features/recommendations/providers/recommendation_providers.dart';
import 'package:Miee/features/search/domain/search_state.dart';
import 'package:Miee/features/search/providers/search_providers.dart';
import 'package:Miee/shared/models/track.dart';

class _FakePC extends StateNotifier<PlaybackState> implements PlayerController {
  _FakePC(super.s);
  @override
  Future<void> togglePlayPause() async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeFav extends StateNotifier<List<Track>> implements FavoritesNotifier {
  _FakeFav() : super(const []);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakePl extends StateNotifier<List<PlaylistHiveModel>>
    implements PlaylistsNotifier {
  _FakePl() : super(const []);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeSearch extends StateNotifier<SearchState> implements SearchNotifier {
  _FakeSearch() : super(const SearchState());
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeArt implements ArtworkResolver {
  @override
  Future<ResolvedArtwork> resolve(
    ArtworkQuery q, {
    bool forceRefresh = false,
  }) async =>
      ResolvedArtwork.neutralFallback();

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeMix extends DailyMixNotifier {
  @override
  Future<DailyMixSnapshot> build() async => DailyMixSnapshot.empty('');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_responsive_ov_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  List<Override> buildOverrides(QueueManager qm, Track track) => [
        currentAuthUserProvider.overrideWithValue(null),
        currentUserProfileProvider.overrideWithValue(null),
        artworkResolverProvider.overrideWithValue(_FakeArt()),
        dailyMixSnapshotProvider.overrideWith(() => _FakeMix()),
        recommendationSectionsProvider.overrideWith(
          (_) async => const RecommendationSections(),
        ),
        favoritesProvider.overrideWith((_) => _FakeFav()),
        userPlaylistsProvider.overrideWith((_) => _FakePl()),
        searchNotifierProvider.overrideWith((_) => _FakeSearch()),
        recentlyPlayedProvider.overrideWith((_) => Stream.value([])),
        queueManagerProvider.overrideWithValue(qm),
        playerControllerProvider.overrideWith(
          (_) => _FakePC(
            PlaybackState(
              status: PlaybackStatus.playing,
              currentTrack: track,
              duration: const Duration(seconds: 215),
              position: const Duration(seconds: 45),
            ),
          ),
        ),
      ];

  testWidgets(
    'DesktopShell + populated SessionQueueView renders with 0 overflows across 1440, 1280, 1100, and 960 px',
    (tester) async {
      const track = Track(
        id: 'track_long_title',
        title: 'An Extraordinarily Long Track Title That Must Ellipsize Cleanly',
        artist: 'Sai Abhyankkar & Collaborators',
        duration: '03:35',
        imageUrl: '',
        filePath: 'C:/Music/master.flac',
      );
      final qm = QueueManager()..setQueue([track], startIndex: 0);

      for (final width in [1440.0, 1280.0, 1100.0, 960.0]) {
        final errors = <String>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details.exceptionAsString());
        };

        tester.view.physicalSize = Size(width, 720);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: buildOverrides(qm, track),
            child: const MaterialApp(
              home: Scaffold(body: DesktopShell()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Session Queue'));
        await tester.pumpAndSettle();
        expect(find.byType(SessionQueueView), findsOneWidget);

        // Verify Crates & Mixes header also fits with Queue open at width
        await tester.tap(find.byTooltip('Crates & Mixes'));
        await tester.pumpAndSettle();

        FlutterError.onError = prevOnError;
        expect(
          errors,
          isEmpty,
          reason: 'Unexpected overflow/layout error at width=$width: $errors',
        );
      }

      tester.view.resetPhysicalSize();
    },
  );
}
