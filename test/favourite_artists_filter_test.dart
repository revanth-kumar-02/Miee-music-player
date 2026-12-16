import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/onboarding/providers/onboarding_providers.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';
import 'package:Miee/features/profile/domain/profile_repository.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/domain/user_profile_repository.dart';
import 'package:Miee/features/profile/presentation/profile_controller.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/settings/presentation/favourite_artists_page.dart';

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

class _InMemoryUserProfileRepository implements UserProfileRepository {
  UserProfile? storedProfile;

  _InMemoryUserProfileRepository([this.storedProfile]);

  @override
  Future<UserProfile?> getUserProfile(String uid) async => storedProfile;

  @override
  Future<void> saveUserProfile(UserProfile profile) async {
    storedProfile = profile;
  }

  @override
  Future<UserProfile> completeOnboarding({
    required String uid,
    required List<ArtistSummary> artists,
    String? displayName,
    String? email,
  }) async {
    final now = DateTime.now();
    final profile = UserProfile(
      uid: uid,
      displayName: displayName ?? 'Miee Listener',
      email: email ?? '',
      selectedArtists: artists,
      selectedArtistIds: artists.map((a) => a.id).toList(),
      onboardingCompleted: true,
      createdAt: now,
      updatedAt: now,
    );
    storedProfile = profile;
    return profile;
  }

  @override
  Future<void> clearCache(String uid) async {}
}

class _TestUserProfileNotifier extends StateNotifier<UserProfileState>
    implements UserProfileNotifier {
  final _InMemoryUserProfileRepository _repo;

  _TestUserProfileNotifier(UserProfile profile, this._repo)
      : super(UserProfileState(profile: profile, isLoading: false));

  @override
  void updateProfileLocally(UserProfile profile) {
    state = UserProfileState(profile: profile, isLoading: false);
    _repo.storedProfile = profile;
  }

  @override
  Future<void> saveProfile(UserProfile profile) async {
    state = UserProfileState(profile: profile, isLoading: false);
    _repo.storedProfile = profile;
  }

  @override
  Future<void> clearCache(String uid) async {}

  @override
  Future<void> loadProfile(String uid) async {}
}

class _DelayedSearchArtistRepository implements ArtistRepository {
  final List<ArtistModel> _catalog;
  final Map<String, Duration> delays;

  _DelayedSearchArtistRepository(this._catalog, {this.delays = const {}});

  @override
  Future<List<ArtistModel>> getPopularArtists({String? language}) async {
    final lang = ArtistModel.normalizeLanguage(language ?? 'All');
    final delay = delays[lang];
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    if (lang.isEmpty || lang == 'all') {
      return _catalog;
    }
    return _catalog.where((a) => a.matchesLanguage(lang)).toList();
  }

  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    String? language,
  }) async {
    final clean = query.trim().toLowerCase();
    final lang = ArtistModel.normalizeLanguage(language ?? 'All');
    final delay = delays['$lang:$clean'] ?? delays[clean];
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    return _catalog.where((a) {
      if (lang.isNotEmpty && lang != 'all' && !a.matchesLanguage(lang)) {
        return false;
      }
      if (clean.isNotEmpty && !a.name.toLowerCase().contains(clean)) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<ArtistModel?> getArtistDetails(String artistId) async => null;

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => [];

  @override
  Future<List<ArtistTopTrack>> getArtistTopTracks(String artistId) async => [];

  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async => [];

  @override
  List<String> getSupportedLanguages() => const [
        'All',
        'Tamil',
        'Hindi',
        'English',
        'Telugu',
        'Malayalam',
      ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Curated dataset canonical language filtering', () {
    late DeezerArtistRepository repo;
    setUp(() {
      repo = DeezerArtistRepository();
    });
    const filterTabs = [
      'All',
      'Tamil',
      'Hindi',
      'English',
      'Telugu',
      'Malayalam',
    ];

    test('All filter returns every artist in curated catalog', () async {
      final all = await repo.getPopularArtists(language: 'All');
      expect(all.length, equals(repo.curatedArtists.length));
      expect(all, isNotEmpty);
    });

    test('Every language tab returns only artists canonically tagged with it',
        () async {
      for (final tab in filterTabs.where((l) => l != 'All')) {
        final filtered = await repo.getPopularArtists(language: tab);
        expect(filtered, isNotEmpty, reason: 'Expected artists for $tab');

        for (final artist in filtered) {
          expect(
            artist.matchesLanguage(tab),
            isTrue,
            reason:
                '${artist.name} (${artist.languages.join(", ")}) must belong to $tab',
          );
        }
      }
    });

    test('Anirudh and Dhanush appear in Tamil & Telugu but NOT Hindi',
        () async {
      final hindi = await repo.getPopularArtists(language: 'Hindi');
      final tamil = await repo.getPopularArtists(language: 'Tamil');
      final telugu = await repo.getPopularArtists(language: 'Telugu');
      final hindiSearchAnirudh =
          await repo.searchArtists('Anirudh', language: 'Hindi');

      expect(tamil.any((a) => a.name == 'Anirudh Ravichander'), isTrue);
      expect(telugu.any((a) => a.name == 'Anirudh Ravichander'), isTrue);
      expect(hindi.any((a) => a.name == 'Anirudh Ravichander'), isFalse);
      expect(hindiSearchAnirudh.any((a) => a.name == 'Anirudh Ravichander'),
          isFalse);

      expect(tamil.any((a) => a.name == 'Dhanush'), isTrue);
      expect(telugu.any((a) => a.name == 'Dhanush'), isTrue);
      expect(hindi.any((a) => a.name == 'Dhanush'), isFalse);
    });

    test('Multi-language artists appear under every matching language',
        () async {
      final tamil = await repo.getPopularArtists(language: 'Tamil');
      final hindi = await repo.getPopularArtists(language: 'Hindi');
      final telugu = await repo.getPopularArtists(language: 'Telugu');
      final malayalam = await repo.getPopularArtists(language: 'Malayalam');

      final arRahman =
          repo.curatedArtists.firstWhere((a) => a.name == 'A. R. Rahman');
      for (final lang in arRahman.languages) {
        final list = await repo.getPopularArtists(language: lang);
        expect(list.any((a) => a.id == arRahman.id), isTrue,
            reason: 'A. R. Rahman must appear under $lang');
      }

      // Shreya Ghoshal spans multiple Indian languages
      expect(hindi.any((a) => a.name == 'Shreya Ghoshal'), isTrue);
      expect(tamil.any((a) => a.name == 'Shreya Ghoshal'), isTrue);
      expect(telugu.any((a) => a.name == 'Shreya Ghoshal'), isTrue);
      expect(malayalam.any((a) => a.name == 'Shreya Ghoshal'), isTrue);
    });

    test('Exact normalized language matching rejects substrings & missing tags',
        () {
      const noLang = ArtistModel(
        id: 'x1',
        name: 'Unknown Tag Artist',
        imageUrl: '',
        languages: [],
      );
      const malayalamArtist = ArtistModel(
        id: 'x2',
        name: 'Vineeth Sreenivasan',
        imageUrl: '',
        languages: ['Malayalam '],
      );
      const englishArtist = ArtistModel(
        id: 'x3',
        name: 'Taylor Swift',
        imageUrl: '',
        languages: ['English'],
      );

      expect(noLang.matchesLanguage('Tamil'), isFalse);
      expect(noLang.matchesLanguage('All'), isTrue);
      expect(malayalamArtist.matchesLanguage(' malayalam '), isTrue);
      expect(malayalamArtist.matchesLanguage('Malay'), isFalse);
      expect(englishArtist.matchesLanguage('Eng'), isFalse);
      expect(englishArtist.matchesLanguage(''), isFalse);
    });

    test('Search composes accurately inside every language filter', () async {
      // Yuvan Shankar Raja is Tamil & Telugu (not Hindi)
      final inTamil =
          await repo.searchArtists('Yuvan', language: 'Tamil');
      final inHindi =
          await repo.searchArtists('Yuvan', language: 'Hindi');
      expect(inTamil.any((a) => a.name.contains('Yuvan')), isTrue);
      expect(inHindi, isEmpty);

      // Multi-language S. P. Balasubrahmanyam appears in both Tamil and Hindi
      final spbInTamil =
          await repo.searchArtists('Balasubrahmanyam', language: 'Tamil');
      final spbInHindi =
          await repo.searchArtists('Balasubrahmanyam', language: 'Hindi');
      expect(spbInTamil.any((a) => a.name.contains('Balasubrahmanyam')), isTrue);
      expect(spbInHindi.any((a) => a.name.contains('Balasubrahmanyam')), isTrue);

      // Arijit Singh is Hindi only
      final arijitInHindi =
          await repo.searchArtists('Arijit', language: 'Hindi');
      final arijitInTamil =
          await repo.searchArtists('Arijit', language: 'Tamil');
      expect(arijitInHindi.any((a) => a.name == 'Arijit Singh'), isTrue);
      expect(arijitInTamil, isEmpty);

      // Taylor Swift is English only
      final taylorInEnglish =
          await repo.searchArtists('Taylor', language: 'English');
      final taylorInMalayalam =
          await repo.searchArtists('Taylor', language: 'Malayalam');
      expect(taylorInEnglish.any((a) => a.name == 'Taylor Swift'), isTrue);
      expect(taylorInMalayalam, isEmpty);
    });
  });

  group('FavouriteArtistsPage UI filtering, persistence & race-condition safety',
      () {
    Widget buildPage({
      required ArtistRepository artistRepo,
      required _InMemoryUserProfileRepository userRepo,
      required UserProfile initialProfile,
    }) {
      final localProfile = ProfileModel.defaultProfile().copyWith(
        displayName: initialProfile.displayName,
        isGuest: false,
      );
      return ProviderScope(
        overrides: [
          currentAuthUserProvider.overrideWith((ref) => null),
          guestModeProvider.overrideWith((ref) => false),
          artistRepositoryProvider.overrideWithValue(artistRepo),
          userProfileRepositoryProvider.overrideWithValue(userRepo),
          userProfileNotifierProvider.overrideWith(
            (ref) => _TestUserProfileNotifier(initialProfile, userRepo),
          ),
          currentUserProfileProvider.overrideWith((ref) => initialProfile),
          profileProvider.overrideWith(
            (ref) => ProfileController(
              _FakeProfileRepository(localProfile),
              ref,
              localProfile,
            ),
          ),
        ],
        child: const MaterialApp(home: FavouriteArtistsPage()),
      );
    }

    UserProfile sampleProfile({List<ArtistSummary> selected = const []}) {
      final now = DateTime(2026, 12, 16);
      return UserProfile(
        uid: 'u_filter_test',
        displayName: 'Test Listener',
        email: 'listener@example.com',
        selectedArtists: selected,
        selectedArtistIds: selected.map((a) => a.id).toList(),
        onboardingCompleted: true,
        createdAt: now,
        updatedAt: now,
      );
    }

    Future<void> tapLanguageChip(WidgetTester tester, String lang) async {
      final listFinder = find.byType(ListView);
      final chip = find.descendant(
        of: listFinder,
        matching: find.text(lang),
      );
      for (var i = 0; i < 10 && chip.evaluate().isEmpty; i++) {
        await tester.drag(listFinder, const Offset(-120, 0));
        await tester.pumpAndSettle();
      }
      if (chip.evaluate().isNotEmpty) {
        final listRect = tester.getRect(listFinder);
        for (var i = 0;
            i < 6 && tester.getRect(chip.first).right > listRect.right - 8;
            i++) {
          await tester.drag(listFinder, const Offset(-100, 0));
          await tester.pumpAndSettle();
        }
        for (var i = 0;
            i < 6 && tester.getRect(chip.first).left < listRect.left + 8;
            i++) {
          await tester.drag(listFinder, const Offset(100, 0));
          await tester.pumpAndSettle();
        }
      }
      await tester.tap(chip.first);
      await tester.pumpAndSettle();
    }

    Future<void> scrollToArtistAndTap(WidgetTester tester, String name,
        {bool tap = true}) async {
      final gridFinder = find.byType(GridView);
      final target = find.descendant(
        of: gridFinder,
        matching: find.text(name),
      );
      for (var i = 0; i < 20 && target.evaluate().isEmpty; i++) {
        await tester.drag(gridFinder, const Offset(0, -180));
        await tester.pumpAndSettle();
      }
      if (target.evaluate().isNotEmpty) {
        final gridRect = tester.getRect(gridFinder);
        for (var i = 0;
            i < 5 && tester.getRect(target.first).bottom > gridRect.bottom - 16;
            i++) {
          await tester.drag(gridFinder, const Offset(0, -120));
          await tester.pumpAndSettle();
        }
      }
      if (tap) {
        await tester.tap(target.first);
        await tester.pumpAndSettle();
      }
    }

    testWidgets(
        'Switches All -> Tamil -> Hindi -> English -> Telugu -> Malayalam cleanly using real dataset & displays full untruncated metadata',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final realRepo = DeezerArtistRepository();
      final userRepo = _InMemoryUserProfileRepository(sampleProfile(
        selected: const [
          ArtistSummary(
            id: '4231801',
            name: 'Anirudh Ravichander',
            imageUrl: '',
            languages: ['Tamil', 'Telugu'],
          ),
        ],
      ));

      await tester.pumpWidget(buildPage(
        artistRepo: realRepo,
        userRepo: userRepo,
        initialProfile: userRepo.storedProfile!,
      ));
      await tester.pumpAndSettle();

      // Initially in All: Anirudh Ravichander appears with Tamil · Telugu
      expect(find.text('Anirudh Ravichander'), findsWidgets);
      expect(find.text('1 of 5 selected'), findsOneWidget);

      // Tap Hindi filter -> Anirudh Ravichander MUST disappear from grid
      // (while Current Selection chip keeps displaying 'Anirudh')
      await tapLanguageChip(tester, 'Hindi');
      expect(find.text('Arijit Singh'), findsOneWidget);
      expect(find.text('A. R. Rahman'), findsOneWidget);
      expect(find.text('Dhanush'), findsNothing);
      expect(find.text('Anirudh'), findsOneWidget);
      expect(find.text('Anirudh Ravichander'), findsNothing);

      // Multi-language Shreya Ghoshal metadata is no longer truncated to 2 languages
      expect(
        find.text('Hindi · Tamil · Telugu · Malayalam · Kannada'),
        findsOneWidget,
      );

      // Tap Tamil -> Anirudh & Dhanush reappear in grid, Arijit disappears
      await tapLanguageChip(tester, 'Tamil');
      expect(find.text('Anirudh'), findsOneWidget);
      expect(find.text('Anirudh Ravichander'), findsOneWidget);
      expect(find.text('Arijit Singh'), findsNothing);
      await scrollToArtistAndTap(tester, 'Dhanush', tap: false);
      expect(find.text('Dhanush'), findsOneWidget);

      // Tap English -> Taylor Swift appears, selected artist count preserved
      await tapLanguageChip(tester, 'English');
      expect(find.text('Taylor Swift'), findsOneWidget);
      expect(find.text('1 of 5 selected'), findsOneWidget);

      // Tap Telugu -> Anirudh appears in Telugu too
      await tapLanguageChip(tester, 'Telugu');
      expect(find.text('Anirudh Ravichander'), findsOneWidget);
      await scrollToArtistAndTap(tester, 'Devi Sri Prasad', tap: false);
      expect(find.text('Devi Sri Prasad'), findsOneWidget);

      // Tap Malayalam -> K. J. Yesudas appears
      await tapLanguageChip(tester, 'Malayalam');
      await scrollToArtistAndTap(tester, 'K. J. Yesudas', tap: false);
      expect(find.text('K. J. Yesudas'), findsOneWidget);
    });

    testWidgets(
        'Preserves selections across filter switches, enforces max 5, composes search, and saves/restores preferences',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final realRepo = DeezerArtistRepository();
      final userRepo = _InMemoryUserProfileRepository(sampleProfile(
        selected: const [
          ArtistSummary(
            id: '69693',
            name: 'A. R. Rahman',
            imageUrl: '',
            languages: ['Tamil', 'Hindi', 'English', 'Telugu', 'Malayalam'],
          ),
        ],
      ));

      await tester.pumpWidget(buildPage(
        artistRepo: realRepo,
        userRepo: userRepo,
        initialProfile: userRepo.storedProfile!,
      ));
      await tester.pumpAndSettle();

      // Search inside Hindi filter
      await tapLanguageChip(tester, 'Hindi');
      await tester.enterText(find.byType(TextField), 'Arijit');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Arijit Singh'), findsOneWidget);

      await tester.tap(find.text('Arijit Singh'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 5 selected'), findsOneWidget);

      // Searching Anirudh while on Hindi must stay empty
      await tester.enterText(find.byType(TextField), 'Anirudh');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('No artists found for "Anirudh"'), findsOneWidget);

      // Clear search and select up to 5 across English and Tamil
      await tester.enterText(find.byType(TextField), '');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await tapLanguageChip(tester, 'English');
      for (final name in ['Taylor Swift', 'The Weeknd', 'Ed Sheeran']) {
        await scrollToArtistAndTap(tester, name);
      }
      expect(find.text('5 of 5 selected'), findsOneWidget);

      // Attempt 6th selection respects max 5 limit and shows feedback
      await scrollToArtistAndTap(tester, 'Drake');
      expect(find.text('5 of 5 selected'), findsOneWidget);
      expect(
        find.text('You can select up to 5 favorite artists.'),
        findsOneWidget,
      );

      // Removing a chip immediately drops count to 4 of 5, then re-adding restores 5 of 5
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pumpAndSettle();
      expect(find.text('4 of 5 selected'), findsOneWidget);
      await scrollToArtistAndTap(tester, 'Drake');
      expect(find.text('5 of 5 selected'), findsOneWidget);

      // Clear floating SnackBar so Save Preferences CTA is unobstructed
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      // Save preferences & reopen
      await tester.tap(find.text('Save Preferences (5 of 5)'));
      await tester.pumpAndSettle();
      expect(userRepo.storedProfile?.selectedArtists.length, equals(5));
      expect(
        userRepo.storedProfile?.selectedArtists.map((a) => a.name),
        containsAll(['A. R. Rahman', 'Arijit Singh', 'Taylor Swift', 'Drake']),
      );

      await tester.pumpWidget(buildPage(
        artistRepo: realRepo,
        userRepo: userRepo,
        initialProfile: userRepo.storedProfile!,
      ));
      await tester.pumpAndSettle();
      expect(find.text('5 of 5 selected'), findsOneWidget);
    });

    testWidgets(
        'Discards stale async responses when rapidly switching languages',
        (tester) async {
      final repo = _DelayedSearchArtistRepository(
        const [
          ArtistModel(
            id: 't1',
            name: 'Anirudh Ravichander',
            imageUrl: '',
            languages: ['Tamil', 'Telugu'],
          ),
          ArtistModel(
            id: 'h1',
            name: 'Arijit Singh',
            imageUrl: '',
            languages: ['Hindi'],
          ),
        ],
        delays: const {
          'tamil': Duration(milliseconds: 300),
          'hindi': Duration(milliseconds: 20),
        },
      );
      final userRepo = _InMemoryUserProfileRepository(sampleProfile());

      await tester.pumpWidget(buildPage(
        artistRepo: repo,
        userRepo: userRepo,
        initialProfile: userRepo.storedProfile!,
      ));
      await tester.pumpAndSettle();

      // Rapidly tap slow Tamil, then fast Hindi before Tamil finishes
      await tester.tap(find.text('Tamil'));
      await tester.pump(const Duration(milliseconds: 10));
      await tester.tap(find.text('Hindi'));
      await tester.pump(const Duration(milliseconds: 30));

      // Wait long enough for slow Tamil request to complete too
      await tester.pump(const Duration(milliseconds: 350));

      // Grid must still show Hindi result only, never overwritten by stale Tamil
      expect(find.text('Arijit Singh'), findsOneWidget);
      expect(find.text('Anirudh Ravichander'), findsNothing);
    });
  });
}
