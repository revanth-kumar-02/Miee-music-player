import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/utils/platform_file_helper.dart';

import '../../../core/sync/supabase_config.dart';
import '../../auth/providers/auth_providers.dart';
import '../domain/user_profile.dart';
import '../presentation/profile_controller.dart';
import '../presentation/widgets/profile_picture_crop_dialog.dart';
import '../providers/profile_providers.dart';

class ProfileImageResult {
  final bool isSuccess;
  final bool isCancelled;
  final String? savedPathOrUrl;
  final String? errorMessage;

  const ProfileImageResult._({
    required this.isSuccess,
    this.isCancelled = false,
    this.savedPathOrUrl,
    this.errorMessage,
  });

  factory ProfileImageResult.success(String pathOrUrl) =>
      ProfileImageResult._(isSuccess: true, savedPathOrUrl: pathOrUrl);

  factory ProfileImageResult.cancelled() =>
      const ProfileImageResult._(isSuccess: false, isCancelled: true);

  factory ProfileImageResult.error(String message) =>
      ProfileImageResult._(isSuccess: false, errorMessage: message);
}

/// Centralized service handling profile picture selection, interactive cropping,
/// cross-platform persistence (Android filesystem + Web base64 data URI), and cloud synchronization.
class ProfileImageService {
  static final ImagePicker _picker = ImagePicker();

  /// Maximum allowed raw image size before rejection (15 MB)
  static const int maxFileSizeBytes = 15 * 1024 * 1024;

  static int _sessionAvatarVersion = 0;

  /// Canonical Supabase Storage object path for a user's avatar.
  static String storagePathForUser(String uid) => '$uid/avatar.jpg';

  /// Legacy root-level object path used in earlier builds.
  static String legacyStoragePathForUser(String uid) => 'avatar_$uid.jpg';

  /// Returns true when [value] looks like a local filesystem path.
  static bool isLocalFilePath(String? value) {
    if (value == null) return false;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    return trimmed.startsWith('/') ||
        trimmed.startsWith('file://') ||
        RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(trimmed);
  }

  /// Returns true when [value] is a relative Supabase Storage object path
  /// (e.g. `<uid>/avatar.jpg` or legacy `avatar_<uid>.jpg`).
  static bool isStoragePath(String? value) {
    if (value == null) return false;
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed.contains('..')) return false;
    if (trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('data:') ||
        trimmed.startsWith('assets/') ||
        isLocalFilePath(trimmed)) {
      return false;
    }
    return true;
  }

  /// Resolves a stored avatar reference (storage path, URL, data URI, asset,
  /// or local file path) into a displayable reference.
  static String? resolveDisplayUrl(String? reference) {
    if (reference == null) return null;
    final trimmed = reference.trim();
    if (trimmed.isEmpty) return null;

    if (!isStoragePath(trimmed)) {
      return trimmed;
    }

    String publicUrl;
    try {
      if (SupabaseConfig.isInitialized) {
        publicUrl = Supabase.instance.client.storage
            .from('avatars')
            .getPublicUrl(trimmed);
      } else {
        publicUrl =
            '${SupabaseConfig.url}/storage/v1/object/public/avatars/$trimmed';
      }
    } catch (_) {
      publicUrl =
          '${SupabaseConfig.url}/storage/v1/object/public/avatars/$trimmed';
    }

    return _sessionAvatarVersion > 0
        ? appendCacheBuster(publicUrl, version: _sessionAvatarVersion)
        : publicUrl;
  }

  /// Picks the authoritative avatar reference:
  /// - Guests: local file/data URI only.
  /// - Authenticated users: cloud `avatarUrl` (or non-local reference) first,
  ///   ignoring stale local device paths from previous installs.
  static String? pickPreferredAvatarReference({
    required bool isGuest,
    String? cloudAvatarUrl,
    String? localProfilePicturePath,
    String? authPhotoUrl,
  }) {
    final local = localProfilePicturePath?.trim();
    if (isGuest) {
      return (local != null && local.isNotEmpty) ? local : null;
    }
    final cloud = cloudAvatarUrl?.trim();
    if (cloud != null && cloud.isNotEmpty && !isLocalFilePath(cloud)) {
      return cloud;
    }
    if (local != null && local.isNotEmpty && !isLocalFilePath(local)) {
      return local;
    }
    final fallback = authPhotoUrl?.trim();
    if (fallback != null && fallback.isNotEmpty) {
      return fallback;
    }
    return (local != null && local.isNotEmpty) ? local : null;
  }

  /// Appends a version query parameter so replacement avatars bypass stale URL caches.
  @visibleForTesting
  static String appendCacheBuster(String url, {int? version}) {
    final v = version ?? DateTime.now().millisecondsSinceEpoch;
    final separator = url.contains('?') ? '&' : '?';
    return '$url${separator}v=$v';
  }

  /// Launches the image picker, validates the selected image, opens the interactive
  /// crop dialog, persists the resulting cropped JPEG, and synchronizes profile state.
  static Future<ProfileImageResult> selectAndCropProfilePicture({
    required BuildContext context,
    required WidgetRef ref,
    required ImageSource source,
  }) async {
    try {
      // 1. Pick image using platform picker
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 95,
      );

      if (pickedFile == null) {
        return ProfileImageResult.cancelled();
      }

      // 2. Read raw bytes (cross-platform compatible: works on web, Android, iOS)
      final Uint8List rawBytes = await pickedFile.readAsBytes();
      if (rawBytes.lengthInBytes < 16) {
        return ProfileImageResult.error('The selected file is too small or invalid.');
      }

      if (rawBytes.lengthInBytes > maxFileSizeBytes) {
        return ProfileImageResult.error(
          'Image size exceeds 15MB limit. Please select a smaller photo.',
        );
      }

      // 3. Fast validation: ensure image can be decoded
      img.Image? probe;
      try {
        probe = img.decodeImage(rawBytes);
      } catch (_) {
        return ProfileImageResult.error(
          'Unsupported or corrupted image file format.',
        );
      }

      if (probe == null) {
        return ProfileImageResult.error(
          'Unsupported or corrupted image file format.',
        );
      }

      if (!context.mounted) return ProfileImageResult.cancelled();

      // 4. Open interactive WhatsApp / Instagram style circular crop dialog
      final Uint8List? croppedBytes = await ProfilePictureCropDialog.show(
        context,
        rawBytes,
      );

      if (croppedBytes == null || croppedBytes.isEmpty) {
        return ProfileImageResult.cancelled();
      }

      // 5. Persist: cloud storage path for authenticated users, local file/data URI for guests
      final authUser = ref.read(currentAuthUserProvider);
      final currentPath = ref.read(profileProvider).profilePicturePath;
      String savedPathOrReference;

      if (authUser != null && SupabaseConfig.hasActiveSupabase) {
        final storagePath = storagePathForUser(authUser.uid);
        try {
          final client = Supabase.instance.client;
          await client.storage.from('avatars').uploadBinary(
                storagePath,
                croppedBytes,
                fileOptions: const FileOptions(
                  upsert: true,
                  contentType: 'image/jpeg',
                ),
              );

          final userProfileRepo = ref.read(userProfileRepositoryProvider);
          final existingCloud =
              await userProfileRepo.getUserProfile(authUser.uid);
          final baseProfile = existingCloud ??
              UserProfile.initial(
                uid: authUser.uid,
                email: authUser.email,
                displayName: authUser.displayName ??
                    ref.read(profileProvider).displayName,
              );
          final updatedCloud = baseProfile.copyWith(avatarUrl: storagePath);
          await userProfileRepo.saveUserProfile(updatedCloud);

          _sessionAvatarVersion++;
          ref
              .read(userProfileNotifierProvider.notifier)
              .updateProfileLocally(updatedCloud);
          savedPathOrReference = storagePath;

          // Clean up any legacy local avatar file only after cloud upload & DB save succeed
          if (!kIsWeb && isLocalFilePath(currentPath)) {
            await PlatformFileHelper.delete(currentPath!);
          }
        } catch (e) {
          debugPrint('[ProfileImageService] Cloud avatar upload failed: $e');
          return ProfileImageResult.error(
            'Failed to upload profile picture. Please check your connection and try again.',
          );
        }
      } else if (kIsWeb) {
        // Guest Web platform: Store as optimized base64 data URI in Hive
        final base64String = base64Encode(croppedBytes);
        savedPathOrReference = 'data:image/jpeg;base64,$base64String';
      } else {
        // Guest Android / Desktop / iOS: Save to application documents directory
        final appDir = await getApplicationDocumentsDirectory();
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final targetPath = '${appDir.path}/profile_avatar_$timestamp.jpg';

        savedPathOrReference =
            await PlatformFileHelper.writeBytes(targetPath, croppedBytes);

        // Clean up previous local avatar file if exists
        if (isLocalFilePath(currentPath)) {
          await PlatformFileHelper.delete(currentPath!);
        }
      }

      // 6. Update local reactive ProfileController & state
      final activeProfile = ref.read(profileProvider);
      await ref.read(profileProvider.notifier).updateProfile(
            displayName: activeProfile.displayName,
            username: activeProfile.username,
            profilePicturePath: savedPathOrReference,
            favoriteGenre: activeProfile.favoriteGenre,
            favoriteArtist: activeProfile.favoriteArtist,
          );

      return ProfileImageResult.success(savedPathOrReference);
    } catch (e) {
      debugPrint('[ProfileImageService] Failed to crop and save profile image: $e');
      return ProfileImageResult.error('Failed to process image: ${e.toString()}');
    }
  }

  /// Removes the custom profile photo and restores default avatar.
  /// Returns true if removal succeeded, or false if remote synchronization failed
  /// (leaving local state intact to avoid inconsistent profile state).
  static Future<bool> removeProfilePicture(
    WidgetRef ref, {
    @visibleForTesting Future<void> Function(String cloudFileName)? removeRemoteStorageFile,
    @visibleForTesting bool? cloudSyncEnabledOverride,
  }) async {
    final currentPath = ref.read(profileProvider).profilePicturePath;
    final authUser = ref.read(currentAuthUserProvider);
    final shouldSyncCloud =
        authUser != null && (cloudSyncEnabledOverride ?? SupabaseConfig.hasActiveSupabase);

    // 1. Update remote storage and profile record first so local state is not
    // cleared if the remote profile update fails.
    if (shouldSyncCloud) {
      final storagePath = storagePathForUser(authUser.uid);
      final legacyPath = legacyStoragePathForUser(authUser.uid);
      try {
        if (removeRemoteStorageFile != null) {
          await removeRemoteStorageFile(storagePath);
        } else {
          await Supabase.instance.client.storage
              .from('avatars')
              .remove([storagePath, legacyPath]);
        }
      } catch (e) {
        debugPrint('[ProfileImageService] Cloud avatar storage delete warning: $e');
      }

      try {
        final userProfileRepo = ref.read(userProfileRepositoryProvider);
        final existingCloud = await userProfileRepo.getUserProfile(authUser.uid);
        final targetProfile =
            existingCloud ?? ref.read(userProfileNotifierProvider).profile;
        if (targetProfile != null) {
          final updatedCloud = targetProfile.copyWith(clearAvatarUrl: true);
          await userProfileRepo.saveUserProfile(updatedCloud);
          ref
              .read(userProfileNotifierProvider.notifier)
              .updateProfileLocally(updatedCloud);
        }
      } catch (e) {
        debugPrint('[ProfileImageService] Cloud profile avatar clear failed: $e');
        return false;
      }
    }

    // 2. Delete local file on non-web if present
    if (!kIsWeb && isLocalFilePath(currentPath)) {
      await PlatformFileHelper.delete(currentPath!);
    }
    _sessionAvatarVersion++;

    // 3. Reset local profile state
    await ref.read(profileProvider.notifier).removeProfilePicture();

    // Ensure in-memory cloud profile state is also cleared when offline
    final cloudProfileState = ref.read(userProfileNotifierProvider).profile;
    if (cloudProfileState != null && cloudProfileState.avatarUrl != null) {
      ref.read(userProfileNotifierProvider.notifier).updateProfileLocally(
            cloudProfileState.copyWith(clearAvatarUrl: true),
          );
    }

    return true;
  }
}
