import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import '../../../core/storage/hive_boxes.dart';
import '../../auth/providers/auth_providers.dart';
import '../data/supabase_user_profile_repository.dart';
import '../domain/user_profile.dart';
import '../domain/user_profile_repository.dart';

final userProfileRepositoryProvider = Provider<UserProfileRepository>((ref) {
  return SupabaseUserProfileRepository();
});

class UserProfileState {
  final UserProfile? profile;
  final bool isLoading;
  final String? errorMessage;

  const UserProfileState({
    this.profile,
    this.isLoading = false,
    this.errorMessage,
  });

  UserProfileState copyWith({
    UserProfile? profile,
    bool? isLoading,
    String? errorMessage,
  }) {
    return UserProfileState(
      profile: profile ?? this.profile,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }
}

class UserProfileNotifier extends StateNotifier<UserProfileState> {
  final Ref _ref;
  final UserProfileRepository _repository;

  UserProfileNotifier(this._ref, this._repository)
      : super(const UserProfileState(isLoading: true)) {
    _listenToAuth();
  }

  void _listenToAuth() {
    _ref.listen(currentAuthUserProvider, (previous, next) {
      if (next == null) {
        _loadGuestProfile();
      } else if (previous?.uid != next.uid) {
        loadProfile(next.uid);
      }
    });

    final currentUser = _ref.read(currentAuthUserProvider);
    if (currentUser != null) {
      loadProfile(currentUser.uid);
    } else {
      _loadGuestProfile();
    }
  }

  void _loadGuestProfile() {
    UserProfile? guestProfile;
    if (Hive.isBoxOpen(HiveBoxes.profile)) {
      final raw =
          Hive.box<dynamic>(HiveBoxes.profile).get('user_profile_guest');
      if (raw is Map) {
        try {
          guestProfile =
              UserProfile.fromMap('guest', Map<String, dynamic>.from(raw));
        } catch (_) {}
      }
    }
    state = UserProfileState(profile: guestProfile, isLoading: false);
  }

  Future<void> saveGuestProfileLocally(UserProfile profile) async {
    if (Hive.isBoxOpen(HiveBoxes.profile)) {
      await Hive.box<dynamic>(HiveBoxes.profile)
          .put('user_profile_guest', profile.toMap());
    }
    if (!mounted) return;
    state = state.copyWith(
      profile: profile,
      isLoading: false,
      errorMessage: null,
    );
  }

  Future<void> loadProfile(String uid) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      var profile = await _repository.getUserProfile(uid);
      if (!mounted) return;
      final currentUser = _ref.read(currentAuthUserProvider);

      if (currentUser != null && currentUser.uid == uid) {
        final authName = currentUser.displayName?.trim();
        final isPlaceholder = profile == null ||
            profile.displayName.isEmpty ||
            profile.displayName == 'Miee Listener' ||
            profile.displayName == 'Miee User';
        if (isPlaceholder && authName != null && authName.isNotEmpty) {
          final updated = (profile ??
                  UserProfile.initial(
                    uid: uid,
                    email: currentUser.email,
                    displayName: authName,
                  ))
              .copyWith(
            displayName: authName,
            email: currentUser.email.isNotEmpty
                ? currentUser.email
                : (profile?.email ?? ''),
          );
          profile = updated;
          await _repository.saveUserProfile(updated);
        }
      }

      if (!mounted) return;
      state = UserProfileState(profile: profile, isLoading: false);
    } catch (e) {
      if (!mounted) return;
      state = UserProfileState(
        profile: null,
        isLoading: false,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> saveProfile(UserProfile profile) async {
    state = state.copyWith(isLoading: true);
    try {
      await _repository.saveUserProfile(profile);
      if (mounted) {
        state = UserProfileState(profile: profile, isLoading: false);
      }
    } catch (e) {
      if (mounted) {
        state = state.copyWith(isLoading: false, errorMessage: e.toString());
      }
      rethrow;
    }
  }

  void updateProfileLocally(UserProfile profile) {
    state = UserProfileState(profile: profile, isLoading: false);
  }

  Future<void> clearCache(String uid) async {
    await _repository.clearCache(uid);
    state = const UserProfileState(profile: null, isLoading: false);
  }
}

final userProfileNotifierProvider =
    StateNotifierProvider<UserProfileNotifier, UserProfileState>((ref) {
  final repo = ref.watch(userProfileRepositoryProvider);
  return UserProfileNotifier(ref, repo);
});

final currentUserProfileProvider = Provider<UserProfile?>((ref) {
  return ref.watch(userProfileNotifierProvider).profile;
});
