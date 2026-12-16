import 'dart:io';

import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/core/sync/supabase_config.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/profile/data/hive_profile_repository.dart';
import 'package:Miee/features/profile/data/profile_image_service.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/domain/user_profile_repository.dart';
import 'package:Miee/features/profile/presentation/profile_controller.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/shared/widgets/profile_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _FakeUserProfileRepo implements UserProfileRepository {
  UserProfile? stored;

  _FakeUserProfileRepo({this.stored});

  @override
  Future<void> clearCache(String uid) async {}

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
  Future<UserProfile?> getUserProfile(String uid) async => stored;

  @override
  Future<void> saveUserProfile(UserProfile profile) async {
    stored = profile;
  }
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_avatar_persist_test_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.profile);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('ProfileImageService storage path & resolution', () {
    test('generates canonical uid/avatar.jpg path and resolves public display URL', () {
      const uid = '123e4567-e89b-12d3-a456-426614174000';
      final path = ProfileImageService.storagePathForUser(uid);
      expect(path, equals('$uid/avatar.jpg'));
      expect(ProfileImageService.isStoragePath(path), isTrue);
      expect(ProfileImageService.isLocalFilePath(path), isFalse);

      final resolved = ProfileImageService.resolveDisplayUrl(path);
      expect(
        resolved,
        startsWith('${SupabaseConfig.url}/storage/v1/object/public/avatars/$uid/avatar.jpg'),
      );
    });

    test('identifies local file paths vs storage paths and picks cloud reference on reinstall', () {
      const deadLocal = '/data/user/0/com.example.miee/app_flutter/profile_avatar_123.jpg';
      const cloudStoragePath = 'user-123/avatar.jpg';

      expect(ProfileImageService.isLocalFilePath(deadLocal), isTrue);
      expect(ProfileImageService.isStoragePath(deadLocal), isFalse);

      // Authenticated user: cloud storage path wins over dead local file path
      final authRef = ProfileImageService.pickPreferredAvatarReference(
        isGuest: false,
        cloudAvatarUrl: cloudStoragePath,
        localProfilePicturePath: deadLocal,
      );
      expect(authRef, equals(cloudStoragePath));

      // Guest user: preserves local file path
      final guestRef = ProfileImageService.pickPreferredAvatarReference(
        isGuest: true,
        cloudAvatarUrl: cloudStoragePath,
        localProfilePicturePath: deadLocal,
      );
      expect(guestRef, equals(deadLocal));
    });
  });

  group('ProfileController cloud avatar restoration', () {
    test('restores cloud storage path into ProfileModel when UserProfile loads after fresh install', () async {
      await Hive.box<dynamic>(HiveBoxes.profile).clear();

      final cloudProfile = UserProfile(
        uid: 'uid-reinstall-1',
        displayName: 'Revanth',
        email: 'rev@example.com',
        avatarUrl: 'uid-reinstall-1/avatar.jpg',
        onboardingCompleted: true,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 12, 16),
      );
      final fakeRepo = _FakeUserProfileRepo(stored: cloudProfile);
      const authUser = AuthUser(
        uid: 'uid-reinstall-1',
        email: 'rev@example.com',
        displayName: 'Revanth',
      );

      final container = ProviderContainer(
        overrides: [
          userProfileRepositoryProvider.overrideWithValue(fakeRepo),
          currentAuthUserProvider.overrideWithValue(authUser),
          guestModeProvider.overrideWith((ref) => false),
          profileProvider.overrideWith((ref) {
            return ProfileController(
              HiveProfileRepository(Hive.box<dynamic>(HiveBoxes.profile)),
              ref,
              ProfileModel.guestProfile().copyWith(
                userId: 'uid-reinstall-1',
                isGuest: false,
                profilePicturePath: '/data/user/0/com.example.miee/app_flutter/dead_old.jpg',
              ),
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      // Trigger profile controller + userProfileNotifierProvider load
      container.read(profileProvider);
      await container.read(userProfileNotifierProvider.notifier).loadProfile('uid-reinstall-1');

      expect(
        container.read(profileProvider).profilePicturePath,
        equals('uid-reinstall-1/avatar.jpg'),
      );
    });
  });

  group('ProfileAvatar widget display resolution', () {
    testWidgets('resolves storage path to NetworkImage', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProfileAvatar(
              imageUrl: 'uid-abc/avatar.jpg',
              size: 64,
              fallbackInitials: 'R',
            ),
          ),
        ),
      );

      final imageFinder = find.byType(Image);
      expect(imageFinder, findsOneWidget);
      final imgWidget = tester.widget<Image>(imageFinder);
      expect(imgWidget.image, isA<NetworkImage>());
      final netImg = imgWidget.image as NetworkImage;
      expect(
        netImg.url,
        contains('/storage/v1/object/public/avatars/uid-abc/avatar.jpg'),
      );
    });
  });
}
