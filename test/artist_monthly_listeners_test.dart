import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/library/presentation/artist_detail_page.dart';
import 'package:Miee/features/media/providers/media_providers.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/onboarding/providers/onboarding_providers.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';
import 'package:Miee/features/profile/domain/profile_repository.dart';
import 'package:Miee/features/profile/presentation/profile_controller.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/providers/youtube_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeProfileRepository implements ProfileRepository {
  @override
  Future<ProfileModel> getProfile({String? userId, bool isGuest = false}) async =>
      ProfileModel.guestProfile();

  @override
  Future<void> saveProfile(ProfileModel profile) async {}
}

class _FakePlayerController extends StateNotifier<PlaybackState>
    implements PlayerController {
  _FakePlayerController() : super(PlaybackState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeYouTubeRepository implements YouTubeRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeArtistRepository implements ArtistRepository {
  @override
  List<String> getSupportedLanguages() => const ['Tamil', 'Hindi', 'Telugu'];

  @override
  Future<List<ArtistModel>> getPopularArtists({String? language}) async =>
      const [];

  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    String? language,
  }) async =>
      const [];

  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async =>
      const [];

  @override
  Future<ArtistModel?> getArtistDetails(String artistId) async => null;

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];

  @override
  Future<List<ArtistTopTrack>> getArtistTopTracks(String artistId) async =>
      const [];
}

void main() {
  group('ArtistModel monthlyListeners formatting & compatibility', () {
    test('formats millions, thousands, and omits null/zero counts', () {
      expect(ArtistModel.formatMonthlyListeners(null), isNull);
      expect(ArtistModel.formatMonthlyListeners(0), isNull);
      expect(ArtistModel.formatMonthlyListeners(-50), isNull);
      expect(
        ArtistModel.formatMonthlyListeners(8800000),
        equals('8.8M monthly listeners'),
      );
      expect(
        ArtistModel.formatMonthlyListeners(45000000),
        equals('45M monthly listeners'),
      );
      expect(
        ArtistModel.formatMonthlyListeners(650000),
        equals('650K monthly listeners'),
      );
      expect(
        ArtistModel.formatMonthlyListeners(950),
        equals('950 monthly listeners'),
      );
    });

    test('fromJson/toJson/fromDeezer preserve backward compatibility and never derive monthlyListeners from fanCount', () {
      // Legacy JSON without monthlyListeners
      final legacy = ArtistModel.fromJson({
        'id': '491',
        'name': 'A. R. Rahman',
        'imageUrl': 'https://example.com/arr.jpg',
        'fanCount': 284432,
      });
      expect(legacy.fanCount, equals(284432));
      expect(legacy.monthlyListeners, isNull);
      expect(legacy.formattedMonthlyListeners, isNull);
      expect(legacy.toJson().containsKey('monthlyListeners'), isFalse);

      // JSON with monthlyListeners
      final withListeners = ArtistModel.fromJson({
        'id': '2145171',
        'name': 'M. M. Keeravani',
        'imageUrl': '',
        'fanCount': 297,
        'monthlyListeners': 9000000,
      });
      expect(withListeners.fanCount, equals(297));
      expect(withListeners.monthlyListeners, equals(9000000));
      expect(
        withListeners.formattedMonthlyListeners,
        equals('9M monthly listeners'),
      );
      expect(withListeners.toJson()['monthlyListeners'], equals(9000000));

      // Deezer payload only populates fanCount
      final fromDeezer = ArtistModel.fromDeezer({
        'id': 4054149,
        'name': 'Sean Roldan',
        'nb_fan': 469,
        'picture_big': 'https://example.com/sean.jpg',
      });
      expect(fromDeezer.fanCount, equals(469));
      expect(fromDeezer.monthlyListeners, isNull);
    });

    test('curated catalog keeps fanCount unchanged and omits unverified monthlyListeners', () {
      final keeravani = DeezerArtistRepository.findCuratedById('2145171');
      expect(keeravani, isNotNull);
      expect(keeravani!.fanCount, equals(297));
      expect(keeravani.monthlyListeners, equals(9000000));

      // Unverified artists (e.g. Sunitha) keep monthlyListeners == null
      final sunitha = DeezerArtistRepository.findCuratedByName('Sunitha');
      expect(sunitha, isNotNull);
      expect(sunitha!.monthlyListeners, isNull);
    });
  });

  group('ArtistDetailPage monthly listeners display', () {
    Widget buildProfile(ArtistModel artist) {
      return ProviderScope(
        overrides: [
          artistRepositoryProvider.overrideWithValue(_FakeArtistRepository()),
          youtubeRepositoryProvider.overrideWithValue(_FakeYouTubeRepository()),
          playerControllerProvider.overrideWith((_) => _FakePlayerController()),
          artistsProvider.overrideWithValue(const []),
          songsProvider.overrideWithValue(const []),
          albumsProvider.overrideWithValue(const []),
          profileProvider.overrideWith(
            (ref) => ProfileController(
              _FakeProfileRepository(),
              ref,
              ProfileModel.guestProfile(),
            ),
          ),
        ],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(412, 915)),
            child: ArtistDetailPage(
              artistId: artist.id,
              initialArtist: artist,
            ),
          ),
        ),
      );
    }

    testWidgets('displays formatted monthly listeners when available',
        (tester) async {
      const artist = ArtistModel(
        id: '2145171',
        name: 'M. M. Keeravani',
        imageUrl: '',
        fanCount: 297,
        monthlyListeners: 8800000,
      );

      await tester.pumpWidget(buildProfile(artist));
      await tester.pumpAndSettle();

      expect(
        find.text('8.8M monthly listeners · 0 tracks available'),
        findsOneWidget,
      );
    });

    testWidgets('omits monthly listeners when unavailable even if fanCount > 0',
        (tester) async {
      const artist = ArtistModel(
        id: 'unknown_artist',
        name: 'Indie Unverified Artist',
        imageUrl: '',
        fanCount: 25000,
        monthlyListeners: null,
      );

      await tester.pumpWidget(buildProfile(artist));
      await tester.pumpAndSettle();

      expect(find.text('0 tracks available'), findsOneWidget);
      expect(find.textContaining('monthly listeners'), findsNothing);
    });
  });
}
