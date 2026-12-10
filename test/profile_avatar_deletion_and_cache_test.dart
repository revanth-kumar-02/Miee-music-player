import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/profile/data/profile_image_service.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';
import 'package:Miee/features/profile/domain/profile_repository.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/domain/user_profile_repository.dart';
import 'package:Miee/features/profile/presentation/profile_controller.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';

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

class _FakeUserProfileRepository implements UserProfileRepository {
  UserProfile? stored;
  bool failOnSave;
  final List<UserProfile> savedProfiles = [];

  _FakeUserProfileRepository({this.stored, this.failOnSave = false});

  @override
  Future<UserProfile?> getUserProfile(String uid) async => stored;

  @override
  Future<void> saveUserProfile(UserProfile profile) async {
    if (failOnSave) {
      throw Exception('Simulated Supabase network error');
    }
    stored = profile;
    savedProfiles.add(profile);
  }

  @override
  Future<UserProfile> completeOnboarding({
    required String uid,
    required List<ArtistSummary> artists,
    String? displayName,
    String? email,
  }) async {
    return stored!;
  }

  @override
  Future<void> clearCache(String uid) async {
    stored = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 10);
  final sampleUserProfile = UserProfile(
    uid: 'user-123',
    displayName: 'Revanth',
    username: 'revanth',
    email: 'rev@example.com',
    avatarUrl: 'https://cdn.example.com/avatars/avatar_user-123.jpg?v=1000',
    onboardingCompleted: true,
    createdAt: now,
    updatedAt: now,
  );

  group('UserProfile.copyWith avatarUrl semantics', () {
    test('Preserves existing avatarUrl when argument is omitted or null without clearAvatarUrl', () {
      final omitted = sampleUserProfile.copyWith(displayName: 'Updated Name');
      expect(omitted.avatarUrl, equals(sampleUserProfile.avatarUrl));
      expect(omitted.displayName, equals('Updated Name'));

      final explicitNullWithoutFlag = sampleUserProfile.copyWith(avatarUrl: null);
      expect(explicitNullWithoutFlag.avatarUrl, equals(sampleUserProfile.avatarUrl));
    });

    test('Explicitly clears avatarUrl to null when clearAvatarUrl is true', () {
      final cleared = sampleUserProfile.copyWith(clearAvatarUrl: true);
      expect(cleared.avatarUrl, isNull);
      expect(cleared.displayName, equals('Revanth'));
      expect(cleared.uid, equals('user-123'));
    });
  });

  group('ProfileImageService avatar cache-busting', () {
    test('Appends versioned cache-buster to static avatar URLs on replacement', () {
      const staticUrl = 'https://xyz.supabase.co/storage/v1/object/public/avatars/avatar_u1.jpg';
      final first = ProfileImageService.appendCacheBuster(staticUrl, version: 1001);
      final second = ProfileImageService.appendCacheBuster(staticUrl, version: 2002);

      expect(first, equals('$staticUrl?v=1001'));
      expect(second, equals('$staticUrl?v=2002'));
      expect(first, isNot(equals(second)));

      const urlWithQuery = '$staticUrl?token=abc';
      expect(
        ProfileImageService.appendCacheBuster(urlWithQuery, version: 3003),
        equals('$urlWithQuery&v=3003'),
      );
    });
  });

  group('ProfileImageService.removeProfilePicture cloud & local consistency', () {
    Future<WidgetRef> pumpTestHarness(
      WidgetTester tester, {
      required _FakeProfileRepository localRepo,
      required _FakeUserProfileRepository cloudRepo,
      required ProfileModel initialLocal,
      required UserProfile initialCloud,
    }) async {
      late WidgetRef capturedRef;
      const authUser = AuthUser(uid: 'user-123', email: 'rev@example.com');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentAuthUserProvider.overrideWith((ref) => authUser),
            userProfileRepositoryProvider.overrideWithValue(cloudRepo),
            profileProvider.overrideWith(
              (ref) => ProfileController(localRepo, ref, initialLocal),
            ),
            userProfileNotifierProvider.overrideWith((ref) {
              final notifier = UserProfileNotifier(ref, cloudRepo);
              notifier.updateProfileLocally(initialCloud);
              return notifier;
            }),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      return capturedRef;
    }

    testWidgets('Successful avatar deletion removes storage file, clears remote avatarUrl, and clears local state', (tester) async {
      final initialLocal = ProfileModel.defaultProfile().copyWith(
        userId: 'user-123',
        isGuest: false,
        profilePicturePath: 'https://cdn.example.com/avatars/avatar_user-123.jpg?v=1000',
      );
      final localRepo = _FakeProfileRepository(initialLocal);
      final cloudRepo = _FakeUserProfileRepository(stored: sampleUserProfile);
      final deletedFiles = <String>[];

      final ref = await pumpTestHarness(
        tester,
        localRepo: localRepo,
        cloudRepo: cloudRepo,
        initialLocal: initialLocal,
        initialCloud: sampleUserProfile,
      );

      final success = await ProfileImageService.removeProfilePicture(
        ref,
        cloudSyncEnabledOverride: true,
        removeRemoteStorageFile: (fileName) async {
          deletedFiles.add(fileName);
        },
      );

      expect(success, isTrue);
      expect(deletedFiles, equals(['avatar_user-123.jpg']));
      expect(cloudRepo.savedProfiles, hasLength(1));
      expect(cloudRepo.savedProfiles.single.avatarUrl, isNull);
      expect(cloudRepo.stored?.avatarUrl, isNull);

      final container = ProviderScope.containerOf(tester.element(find.byType(SizedBox)));
      expect(container.read(profileProvider).profilePicturePath, isNull);
      expect(container.read(userProfileNotifierProvider).profile?.avatarUrl, isNull);
    });

    testWidgets('Remote profile save failure aborts local deletion to prevent inconsistent state', (tester) async {
      const existingUrl = 'https://cdn.example.com/avatars/avatar_user-123.jpg?v=1000';
      final initialLocal = ProfileModel.defaultProfile().copyWith(
        userId: 'user-123',
        isGuest: false,
        profilePicturePath: existingUrl,
      );
      final localRepo = _FakeProfileRepository(initialLocal);
      final cloudRepo = _FakeUserProfileRepository(
        stored: sampleUserProfile,
        failOnSave: true,
      );

      final ref = await pumpTestHarness(
        tester,
        localRepo: localRepo,
        cloudRepo: cloudRepo,
        initialLocal: initialLocal,
        initialCloud: sampleUserProfile,
      );

      final success = await ProfileImageService.removeProfilePicture(
        ref,
        cloudSyncEnabledOverride: true,
        removeRemoteStorageFile: (_) async {},
      );

      expect(success, isFalse);
      expect(cloudRepo.stored?.avatarUrl, equals(existingUrl));

      final container = ProviderScope.containerOf(tester.element(find.byType(SizedBox)));
      expect(container.read(profileProvider).profilePicturePath, equals(existingUrl));
      expect(container.read(userProfileNotifierProvider).profile?.avatarUrl, equals(existingUrl));
    });

    testWidgets('Storage deletion failure logs warning without blocking profile avatarUrl clear', (tester) async {
      final initialLocal = ProfileModel.defaultProfile().copyWith(
        userId: 'user-123',
        isGuest: false,
        profilePicturePath: 'https://cdn.example.com/avatars/avatar_user-123.jpg?v=1000',
      );
      final localRepo = _FakeProfileRepository(initialLocal);
      final cloudRepo = _FakeUserProfileRepository(stored: sampleUserProfile);

      final ref = await pumpTestHarness(
        tester,
        localRepo: localRepo,
        cloudRepo: cloudRepo,
        initialLocal: initialLocal,
        initialCloud: sampleUserProfile,
      );

      final success = await ProfileImageService.removeProfilePicture(
        ref,
        cloudSyncEnabledOverride: true,
        removeRemoteStorageFile: (_) async {
          throw Exception('Object not found');
        },
      );

      expect(success, isTrue);
      expect(cloudRepo.stored?.avatarUrl, isNull);

      final container = ProviderScope.containerOf(tester.element(find.byType(SizedBox)));
      expect(container.read(profileProvider).profilePicturePath, isNull);
      expect(container.read(userProfileNotifierProvider).profile?.avatarUrl, isNull);
    });
  });
}
