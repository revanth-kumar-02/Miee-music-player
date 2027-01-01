import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/providers.dart';
import '../../../shared/models/music_item.dart';
import '../../library/providers/cloud_library_providers.dart';
import '../../library/providers/library_providers.dart';
import '../../onboarding/providers/onboarding_providers.dart';
import '../../profile/providers/profile_providers.dart';
import '../../search/domain/search_deduplicator.dart';
import '../../youtube/providers/youtube_providers.dart';
import '../data/radio_service.dart';
import '../domain/radio_models.dart';
import '../data/recommendation_service.dart';

final radioServiceProvider = Provider<RadioService>((ref) {
  return RadioService(
    youtubeRepo: ref.watch(youtubeRepositoryProvider),
    artistRepo: ref.watch(artistRepositoryProvider),
  );
});

class RadioSessionNotifier extends StateNotifier<RadioSessionState> {
  final Ref _ref;
  final RadioService _radioService;
  bool _isGenerating = false;
  int _consecutiveEmptyAttempts = 0;
  static const int _maxConsecutiveEmptyAttempts = 2;

  RadioSessionNotifier(this._ref, this._radioService)
      : super(const RadioSessionState());

  RadioContextSignals _collectSignals() {
    final favorites = _ref.read(favoritesProvider);
    final savedAlbums = _ref.read(savedAlbumsProvider).items;
    final followedArtists = _ref.read(followedArtistsProvider).items;
    final profile = _ref.read(currentUserProfileProvider);
    final queue = _ref.read(queueManagerProvider).queue;

    final likedKeys = <String>{
      for (final f in favorites) ...[
        RecommendationService.normalizeKey(f.title, f.artist),
        ...RecommendationService.extractAllTrackIds(f),
      ],
    };
    final queuedKeys = <String>{
      for (final q in queue)
        SearchDeduplicator.computeLanguageAgnosticRecordingKey(q),
    };

    return RadioContextSignals(
      likedTrackKeys: likedKeys,
      savedAlbumKeys: savedAlbums.map((a) => a.albumKey).toSet(),
      followedArtistKeys: followedArtists.map((a) => a.artistKey).toSet(),
      preferredLanguages: profile?.preferredLanguages ?? const [],
      alreadyQueuedOrPlayedKeys: queuedKeys,
    );
  }

  /// Starts a Song Radio session seeded from [seedTrack] without resetting
  /// playback unexpectedly.
  Future<void> startSongRadio(MusicItem seedTrack) async {
    if (_isGenerating) return;
    _isGenerating = true;
    _consecutiveEmptyAttempts = 0;

    final initialSeed = RadioSeed.fromTrack(seedTrack);
    state = RadioSessionState(
      status: RadioSessionStatus.loading,
      seed: initialSeed,
    );

    try {
      final result = await _radioService.generateSongRadio(
        seedTrack: seedTrack,
        signals: _collectSignals(),
        limit: 15,
      );
      if (!mounted) return;
      if (result.tracks.isEmpty) {
        state = state.copyWith(
          status: RadioSessionStatus.empty,
          seed: result.seed,
          diagnostics: result.diagnostics,
          errorMessage: 'No similar tracks found for this radio session.',
        );
        return;
      }
      final queue = [seedTrack, ...result.tracks];
      _ref.read(playerControllerProvider.notifier).setQueue(
            queue,
            startIndex: 0,
            playingFrom: result.seed.displayLabel,
          );
      state = RadioSessionState(
        status: RadioSessionStatus.active,
        seed: result.seed,
        generationCount: 1,
        lastAppendedCount: result.tracks.length,
        diagnostics: result.diagnostics,
      );
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(
        status: RadioSessionStatus.error,
        errorMessage: 'Unable to start Song Radio right now.',
      );
    } finally {
      _isGenerating = false;
    }
  }

  /// Starts an Artist Radio session seeded from [artistName].
  Future<void> startArtistRadio(
    String artistName, {
    String? expectedLanguage,
  }) async {
    if (_isGenerating || artistName.trim().isEmpty) return;
    _isGenerating = true;
    _consecutiveEmptyAttempts = 0;

    final initialSeed = RadioSeed.fromArtist(
      artistName,
      expectedLanguage: expectedLanguage,
    );
    state = RadioSessionState(
      status: RadioSessionStatus.loading,
      seed: initialSeed,
    );

    try {
      final result = await _radioService.generateArtistRadio(
        artistName: artistName,
        signals: _collectSignals(),
        expectedLanguage: expectedLanguage,
        limit: 15,
      );
      if (!mounted) return;
      if (result.tracks.isEmpty) {
        state = state.copyWith(
          status: RadioSessionStatus.empty,
          seed: result.seed,
          diagnostics: result.diagnostics,
          errorMessage: 'No matching tracks found for $artistName Radio.',
        );
        return;
      }
      _ref.read(playerControllerProvider.notifier).setQueue(
            result.tracks,
            startIndex: 0,
            playingFrom: result.seed.displayLabel,
          );
      state = RadioSessionState(
        status: RadioSessionStatus.active,
        seed: result.seed,
        generationCount: 1,
        lastAppendedCount: result.tracks.length,
        diagnostics: result.diagnostics,
      );
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(
        status: RadioSessionStatus.error,
        errorMessage: 'Unable to start Artist Radio right now.',
      );
    } finally {
      _isGenerating = false;
    }
  }

  /// Appends additional diverse tracks when the active radio queue runs low.
  /// Prevents concurrent requests and infinite retry loops on empty pools.
  Future<void> loadMoreIfNeeded({int lowThreshold = 3}) async {
    final activeSeed = state.seed;
    if (activeSeed == null ||
        !state.isActive ||
        _isGenerating ||
        _consecutiveEmptyAttempts >= _maxConsecutiveEmptyAttempts) {
      return;
    }

    final queueManager = _ref.read(queueManagerProvider);
    final remaining =
        queueManager.queue.length - (queueManager.currentIndex + 1);
    if (remaining > lowThreshold) return;

    _isGenerating = true;
    state = state.copyWith(
      status: RadioSessionStatus.loadingMore,
      clearError: true,
    );

    try {
      final signals = _collectSignals();
      final result =
          activeSeed.mode == RadioMode.song && activeSeed.track != null
              ? await _radioService.generateSongRadio(
                  seedTrack: activeSeed.track!,
                  signals: signals,
                  limit: 10,
                )
              : await _radioService.generateArtistRadio(
                  artistName: activeSeed.artistName,
                  signals: signals,
                  expectedLanguage: activeSeed.expectedLanguage,
                  limit: 10,
                );

      if (!mounted) return;
      if (result.tracks.isEmpty) {
        _consecutiveEmptyAttempts++;
        state = state.copyWith(
          status: RadioSessionStatus.active,
          lastAppendedCount: 0,
          diagnostics: result.diagnostics,
        );
        return;
      }

      _consecutiveEmptyAttempts = 0;
      final controller = _ref.read(playerControllerProvider.notifier);
      for (final track in result.tracks) {
        unawaited(controller.addTrackToQueue(track));
      }
      state = state.copyWith(
        status: RadioSessionStatus.active,
        generationCount: state.generationCount + 1,
        lastAppendedCount: result.tracks.length,
        diagnostics: result.diagnostics,
      );
    } catch (_) {
      _consecutiveEmptyAttempts++;
      if (!mounted) return;
      state = state.copyWith(
        status: RadioSessionStatus.active,
        errorMessage: 'Could not load more radio tracks.',
      );
    } finally {
      _isGenerating = false;
    }
  }

  /// Ends the active radio session without disrupting current queue playback.
  void endRadio() {
    _isGenerating = false;
    _consecutiveEmptyAttempts = 0;
    try {
      _ref.read(playerControllerProvider.notifier).setRadioSessionActive(false);
    } catch (_) {}
    state = const RadioSessionState();
  }
}

final radioSessionProvider =
    StateNotifierProvider<RadioSessionNotifier, RadioSessionState>((ref) {
  return RadioSessionNotifier(ref, ref.watch(radioServiceProvider));
});
