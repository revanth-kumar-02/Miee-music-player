import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/providers/auth_providers.dart';
import '../data/cloud_library_repository.dart';
import '../domain/cloud_library_models.dart';

final cloudLibraryRepositoryProvider = Provider<CloudLibraryRepository>((ref) {
  return SupabaseCloudLibraryRepository();
});

class SavedAlbumsState {
  final List<SavedAlbum> items;
  final bool isLoading;
  final bool hasLoadedFromCloud;
  final String? errorMessage;
  final Set<String> pendingKeys;

  const SavedAlbumsState({
    this.items = const [],
    this.isLoading = false,
    this.hasLoadedFromCloud = false,
    this.errorMessage,
    this.pendingKeys = const {},
  });

  bool containsKey(String albumKey) => items.any((a) => a.albumKey == albumKey);

  SavedAlbumsState copyWith({
    List<SavedAlbum>? items,
    bool? isLoading,
    bool? hasLoadedFromCloud,
    String? errorMessage,
    bool clearError = false,
    Set<String>? pendingKeys,
  }) {
    return SavedAlbumsState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      hasLoadedFromCloud: hasLoadedFromCloud ?? this.hasLoadedFromCloud,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      pendingKeys: pendingKeys ?? this.pendingKeys,
    );
  }
}

class SavedAlbumsNotifier extends StateNotifier<SavedAlbumsState> {
  final CloudLibraryRepository _repo;
  final String? _userId;

  SavedAlbumsNotifier(this._repo, this._userId)
      : super(const SavedAlbumsState()) {
    final userId = _userId;
    if (userId != null && userId.isNotEmpty) {
      final cached = _repo.readCachedAlbums(userId);
      if (cached.isNotEmpty) {
        state = state.copyWith(items: cached);
      }
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null || userId.isEmpty) {
      state = const SavedAlbumsState();
      return;
    }
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final remote = await _repo.fetchSavedAlbums(userId);
      if (!mounted) return;
      state = state.copyWith(
        items: _dedupeSorted(remote),
        isLoading: false,
        hasLoadedFromCloud: true,
        clearError: true,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Unable to sync saved albums right now.',
      );
    }
  }

  /// Optimistically saves [album] and rolls back if cloud persistence fails.
  Future<bool> saveAlbum(SavedAlbum album) async {
    final userId = _userId;
    if (userId == null || userId.isEmpty) {
      state = state.copyWith(errorMessage: 'Sign in to save albums.');
      return false;
    }
    if (state.pendingKeys.contains(album.albumKey) ||
        state.containsKey(album.albumKey)) {
      return state.containsKey(album.albumKey);
    }

    final previous = state.items;
    final optimistic = _dedupeSorted([album, ...previous]);
    state = state.copyWith(
      items: optimistic,
      clearError: true,
      pendingKeys: {...state.pendingKeys, album.albumKey},
    );

    try {
      await _repo.saveAlbum(userId, album);
      await _repo.cacheAlbums(userId, optimistic);
      if (!mounted) return true;
      state = state.copyWith(
        pendingKeys: {...state.pendingKeys}..remove(album.albumKey),
        clearError: true,
      );
      return true;
    } catch (_) {
      if (!mounted) return false;
      state = state.copyWith(
        items: previous,
        pendingKeys: {...state.pendingKeys}..remove(album.albumKey),
        errorMessage: 'Could not save album. Please check your connection.',
      );
      return false;
    }
  }

  /// Optimistically removes [albumKey] and rolls back if cloud removal fails.
  Future<bool> removeAlbum(String albumKey) async {
    final userId = _userId;
    if (userId == null || userId.isEmpty) return false;
    if (state.pendingKeys.contains(albumKey) || !state.containsKey(albumKey)) {
      return false;
    }

    final previous = state.items;
    final optimistic =
        previous.where((a) => a.albumKey != albumKey).toList(growable: false);
    state = state.copyWith(
      items: optimistic,
      clearError: true,
      pendingKeys: {...state.pendingKeys, albumKey},
    );

    try {
      await _repo.removeSavedAlbum(userId, albumKey);
      await _repo.cacheAlbums(userId, optimistic);
      if (!mounted) return true;
      state = state.copyWith(
        pendingKeys: {...state.pendingKeys}..remove(albumKey),
        clearError: true,
      );
      return true;
    } catch (_) {
      if (!mounted) return false;
      state = state.copyWith(
        items: previous,
        pendingKeys: {...state.pendingKeys}..remove(albumKey),
        errorMessage: 'Could not remove album. Please check your connection.',
      );
      return false;
    }
  }

  Future<bool> toggleSaveAlbum(SavedAlbum album) {
    return state.containsKey(album.albumKey)
        ? removeAlbum(album.albumKey)
        : saveAlbum(album);
  }

  List<SavedAlbum> _dedupeSorted(List<SavedAlbum> source) {
    final seen = <String>{};
    final deduped = <SavedAlbum>[];
    for (final a in source) {
      if (seen.add(a.albumKey)) deduped.add(a);
    }
    deduped.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return deduped;
  }
}

final savedAlbumsProvider =
    StateNotifierProvider<SavedAlbumsNotifier, SavedAlbumsState>((ref) {
  final repo = ref.watch(cloudLibraryRepositoryProvider);
  final userId = ref.watch(currentAuthUserProvider.select((u) => u?.uid));
  return SavedAlbumsNotifier(repo, userId);
});

final isAlbumSavedProvider = Provider.family<bool, String>((ref, albumKey) {
  return ref.watch(savedAlbumsProvider.select((s) => s.containsKey(albumKey)));
});

class FollowedArtistsState {
  final List<FollowedArtist> items;
  final bool isLoading;
  final bool hasLoadedFromCloud;
  final String? errorMessage;
  final Set<String> pendingKeys;

  const FollowedArtistsState({
    this.items = const [],
    this.isLoading = false,
    this.hasLoadedFromCloud = false,
    this.errorMessage,
    this.pendingKeys = const {},
  });

  bool containsKey(String artistKey) =>
      items.any((a) => a.artistKey == artistKey);

  FollowedArtistsState copyWith({
    List<FollowedArtist>? items,
    bool? isLoading,
    bool? hasLoadedFromCloud,
    String? errorMessage,
    bool clearError = false,
    Set<String>? pendingKeys,
  }) {
    return FollowedArtistsState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      hasLoadedFromCloud: hasLoadedFromCloud ?? this.hasLoadedFromCloud,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      pendingKeys: pendingKeys ?? this.pendingKeys,
    );
  }
}

class FollowedArtistsNotifier extends StateNotifier<FollowedArtistsState> {
  final CloudLibraryRepository _repo;
  final String? _userId;

  FollowedArtistsNotifier(this._repo, this._userId)
      : super(const FollowedArtistsState()) {
    final userId = _userId;
    if (userId != null && userId.isNotEmpty) {
      final cached = _repo.readCachedArtists(userId);
      if (cached.isNotEmpty) {
        state = state.copyWith(items: cached);
      }
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null || userId.isEmpty) {
      state = const FollowedArtistsState();
      return;
    }
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final remote = await _repo.fetchFollowedArtists(userId);
      if (!mounted) return;
      state = state.copyWith(
        items: _dedupeSorted(remote),
        isLoading: false,
        hasLoadedFromCloud: true,
        clearError: true,
      );
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Unable to sync followed artists right now.',
      );
    }
  }

  Future<bool> followArtist(FollowedArtist artist) async {
    final userId = _userId;
    if (userId == null || userId.isEmpty) {
      state = state.copyWith(errorMessage: 'Sign in to follow artists.');
      return false;
    }
    if (state.pendingKeys.contains(artist.artistKey) ||
        state.containsKey(artist.artistKey)) {
      return state.containsKey(artist.artistKey);
    }

    final previous = state.items;
    final optimistic = _dedupeSorted([artist, ...previous]);
    state = state.copyWith(
      items: optimistic,
      clearError: true,
      pendingKeys: {...state.pendingKeys, artist.artistKey},
    );

    try {
      await _repo.followArtist(userId, artist);
      await _repo.cacheArtists(userId, optimistic);
      if (!mounted) return true;
      state = state.copyWith(
        pendingKeys: {...state.pendingKeys}..remove(artist.artistKey),
        clearError: true,
      );
      return true;
    } catch (_) {
      if (!mounted) return false;
      state = state.copyWith(
        items: previous,
        pendingKeys: {...state.pendingKeys}..remove(artist.artistKey),
        errorMessage: 'Could not follow artist. Please check your connection.',
      );
      return false;
    }
  }

  Future<bool> unfollowArtist(String artistKey) async {
    final userId = _userId;
    if (userId == null || userId.isEmpty) return false;
    if (state.pendingKeys.contains(artistKey) ||
        !state.containsKey(artistKey)) {
      return false;
    }

    final previous = state.items;
    final optimistic =
        previous.where((a) => a.artistKey != artistKey).toList(growable: false);
    state = state.copyWith(
      items: optimistic,
      clearError: true,
      pendingKeys: {...state.pendingKeys, artistKey},
    );

    try {
      await _repo.unfollowArtist(userId, artistKey);
      await _repo.cacheArtists(userId, optimistic);
      if (!mounted) return true;
      state = state.copyWith(
        pendingKeys: {...state.pendingKeys}..remove(artistKey),
        clearError: true,
      );
      return true;
    } catch (_) {
      if (!mounted) return false;
      state = state.copyWith(
        items: previous,
        pendingKeys: {...state.pendingKeys}..remove(artistKey),
        errorMessage:
            'Could not unfollow artist. Please check your connection.',
      );
      return false;
    }
  }

  Future<bool> toggleFollowArtist(FollowedArtist artist) {
    return state.containsKey(artist.artistKey)
        ? unfollowArtist(artist.artistKey)
        : followArtist(artist);
  }

  List<FollowedArtist> _dedupeSorted(List<FollowedArtist> source) {
    final seen = <String>{};
    final deduped = <FollowedArtist>[];
    for (final a in source) {
      if (seen.add(a.artistKey)) deduped.add(a);
    }
    deduped.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return deduped;
  }
}

final followedArtistsProvider =
    StateNotifierProvider<FollowedArtistsNotifier, FollowedArtistsState>((ref) {
  final repo = ref.watch(cloudLibraryRepositoryProvider);
  final userId = ref.watch(currentAuthUserProvider.select((u) => u?.uid));
  return FollowedArtistsNotifier(repo, userId);
});

final isArtistFollowedProvider =
    Provider.family<bool, String>((ref, artistKey) {
  return ref
      .watch(followedArtistsProvider.select((s) => s.containsKey(artistKey)));
});
