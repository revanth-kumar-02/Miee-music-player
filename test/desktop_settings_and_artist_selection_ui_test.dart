import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/desktop/presentation/views/desktop_settings_view.dart';
import 'package:Miee/features/media/providers/media_providers.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/onboarding/presentation/artist_selection_page.dart';
import 'package:Miee/features/onboarding/providers/onboarding_providers.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';
import 'package:Miee/features/profile/domain/profile_repository.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/presentation/profile_controller.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/settings/domain/settings_model.dart';
import 'package:Miee/features/settings/presentation/settings_controller.dart';
import 'package:Miee/shared/widgets/profile_avatar.dart';

class _MockSettingsController extends StateNotifier<SettingsModel>
    implements SettingsController {
  _MockSettingsController() : super(const SettingsModel());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockMediaLibraryService extends StateNotifier<MediaLibraryState>
    implements MediaLibraryService {
  _MockMediaLibraryService() : super(MediaLibraryState.initial());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockSearchHistoryNotifier extends StateNotifier<List<String>>
    implements SearchHistoryNotifier {
  _MockSearchHistoryNotifier() : super(const []);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProfileRepository implements ProfileRepository {
  ProfileModel stored;
  _FakeProfileRepository(this.stored);
  @override
  Future<ProfileModel> getProfile({String? userId, bool isGuest = false}) async =>
      stored;
  @override
  Future<void> saveProfile(ProfileModel profile) async {
    stored = profile;
  }
}

class _FakeArtistRepository implements ArtistRepository {
  static final _artists = [
    const ArtistModel(
      id: 'ar_rahman',
      name: 'A. R. Rahman',
      imageUrl: '',
      languages: ['Tamil', 'Hindi'],
      fanCount: 500000,
    ),
    const ArtistModel(
      id: 'anirudh',
      name: 'Anirudh Ravichander',
      imageUrl: '',
      languages: ['Tamil'],
      fanCount: 300000,
    ),
    const ArtistModel(
      id: 'arijit',
      name: 'Arijit Singh',
      imageUrl: '',
      languages: ['Hindi'],
      fanCount: 800000,
    ),
    const ArtistModel(
      id: 'weeknd',
      name: 'The Weeknd',
      imageUrl: '',
      languages: ['English'],
      fanCount: 900000,
    ),
  ];

  @override
  List<String> getSupportedLanguages() => const ['Tamil', 'Hindi', 'English'];

  @override
  Future<List<ArtistModel>> getPopularArtists({String? language}) async {
    if (language == null || language == 'All') return _artists;
    return _artists.where((a) => a.languages.contains(language)).toList();
  }

  @override
  Future<List<ArtistModel>> searchArtists(String query, {String? language}) async =>
      _artists.where((a) => a.name.toLowerCase().contains(query.toLowerCase())).toList();

  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async => const [];

  @override
  Future<ArtistModel?> getArtistDetails(String artistId) async => null;

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];

  @override
  Future<List<ArtistTopTrack>> getArtistTopTracks(String artistId) async => const [];
}

String _sampleDataUri() {
  final image = img.Image(width: 24, height: 24);
  for (int y = 0; y < 24; y++) {
    for (int x = 0; x < 24; x++) {
      image.setPixelRgba(x, y, 40, 120, 220, 255);
    }
  }
  final bytes = Uint8List.fromList(img.encodeJpg(image, quality: 85));
  return 'data:image/jpeg;base64,${base64Encode(bytes)}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Task A: DesktopSettingsView ProfileAvatar integration', () {
    Widget buildDesktopSettings({
      required AuthUser? authUser,
      required UserProfile? cloudProfile,
      required ProfileModel localProfile,
      required bool isGuest,
    }) {
      return ProviderScope(
        overrides: [
          settingsControllerProvider.overrideWith((_) => _MockSettingsController()),
          mediaLibraryServiceProvider.overrideWith((_) => _MockMediaLibraryService()),
          searchHistoryProvider.overrideWith((_) => _MockSearchHistoryNotifier()),
          currentAuthUserProvider.overrideWith((_) => authUser),
          currentUserProfileProvider.overrideWith((_) => cloudProfile),
          guestModeProvider.overrideWith((_) => isGuest),
          profileProvider.overrideWith(
            (ref) => ProfileController(_FakeProfileRepository(localProfile), ref, localProfile),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: DesktopSettingsView(),
          ),
        ),
      );
    }

    testWidgets('Authenticated user with avatar renders ProfileAvatar and Edit Photo menu with Replace/Remove', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final dataUri = _sampleDataUri();
      final now = DateTime(2026, 12, 10);
      final cloudProfile = UserProfile(
        uid: 'u1',
        displayName: 'Revanth',
        email: 'rev@example.com',
        avatarUrl: dataUri,
        createdAt: now,
        updatedAt: now,
      );
      final localProfile = ProfileModel.defaultProfile().copyWith(
        userId: 'u1',
        isGuest: false,
        displayName: 'Revanth',
        profilePicturePath: dataUri,
      );

      await tester.pumpWidget(
        buildDesktopSettings(
          authUser: const AuthUser(uid: 'u1', email: 'rev@example.com'),
          cloudProfile: cloudProfile,
          localProfile: localProfile,
          isGuest: false,
        ),
      );
      await tester.pumpAndSettle();

      final avatarFinder = find.byType(ProfileAvatar);
      expect(avatarFinder, findsOneWidget);
      final avatar = tester.widget<ProfileAvatar>(avatarFinder);
      expect(avatar.imageUrl, equals(dataUri));
      expect(avatar.size, equals(44));
      expect(avatar.onTap, isNotNull);

      expect(find.text('Edit Photo'), findsOneWidget);
      await tester.tap(find.text('Edit Photo'));
      await tester.pumpAndSettle();

      expect(find.text('Replace Photo'), findsOneWidget);
      expect(find.text('Remove Photo'), findsOneWidget);
    });

    testWidgets('Authenticated user without avatar shows Add Photo and fallback initial', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final localProfile = ProfileModel.defaultProfile().copyWith(
        userId: 'u1',
        isGuest: false,
        displayName: 'Revanth',
      );

      await tester.pumpWidget(
        buildDesktopSettings(
          authUser: const AuthUser(uid: 'u1', email: 'rev@example.com'),
          cloudProfile: null,
          localProfile: localProfile,
          isGuest: false,
        ),
      );
      await tester.pumpAndSettle();

      final avatar = tester.widget<ProfileAvatar>(find.byType(ProfileAvatar));
      expect(avatar.imageUrl, isNull);
      expect(avatar.fallbackInitials, equals('rev'));
      expect(find.text('Add Photo'), findsOneWidget);
    });

    testWidgets('Guest session hides photo edit controls and disables avatar tap', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        buildDesktopSettings(
          authUser: null,
          cloudProfile: null,
          localProfile: ProfileModel.defaultProfile(),
          isGuest: true,
        ),
      );
      await tester.pumpAndSettle();

      final avatar = tester.widget<ProfileAvatar>(find.byType(ProfileAvatar));
      expect(avatar.onTap, isNull);
      expect(find.text('Add Photo'), findsNothing);
      expect(find.text('Edit Photo'), findsNothing);
    });
  });

  group('Task B: ArtistSelectionPage circular grid consistency', () {
    testWidgets('Renders circular ArtistAvatar grid, updates selection count, and preserves selection across language toggles', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            artistRepositoryProvider.overrideWithValue(_FakeArtistRepository()),
          ],
          child: const MaterialApp(
            home: ArtistSelectionPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Uses open GridView and ArtistAvatar instead of old horizontal ListView cards
      expect(find.byType(GridView), findsWidgets);
      expect(find.byType(ArtistAvatar), findsWidgets);
      expect(find.text('0 of 9 selected'), findsOneWidget);

      // Select A. R. Rahman
      await tester.tap(find.text('A. R. Rahman').first);
      await tester.pumpAndSettle();
      expect(find.text('1 of 9 selected'), findsOneWidget);
      expect(find.text('Select 4 more artists to continue.'), findsOneWidget);

      // Toggle off 'English' language filter chip and verify selection is preserved
      await tester.tap(find.text('English').first);
      await tester.pumpAndSettle();
      expect(find.text('1 of 9 selected'), findsOneWidget);
      expect(find.text('A. R. Rahman'), findsWidgets);
    });
  });
}
