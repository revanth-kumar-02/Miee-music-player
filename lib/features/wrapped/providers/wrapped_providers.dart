import 'dart:async' show unawaited;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import '../../../core/storage/adapters/playback_history_entry.dart';
import '../../../core/storage/hive_boxes.dart';
import '../../auth/providers/auth_providers.dart';
import '../data/wrapped_service.dart';
import '../domain/wrapped_models.dart';

/// Selected timeframe filter for Wrapped: 'year', 'month', or 'all'
final wrappedTimeframeProvider = StateProvider<String>((ref) => 'year');

/// Target calendar year for annual recaps (defaults to current UTC year)
final wrappedTargetYearProvider =
    StateProvider<int>((ref) => DateTime.now().toUtc().year);

/// Whether the user has explicitly requested sample demo mode
final wrappedForceSampleProvider = StateProvider<bool>((ref) => false);

/// Optional reference clock override for deterministic release-schedule tests
final wrappedReferenceTimeProvider = StateProvider<DateTime?>((ref) => null);

/// Force eligibility toggle for review/testing
final wrappedForceEligibleProvider = StateProvider<bool>((ref) => false);

/// Selected annual edition year being viewed by user (null = latest released edition)
final wrappedSelectedEditionYearProvider = StateProvider<int?>((ref) => null);

/// Stream provider that listens to playback history box mutations for reactive recap recomputation
final playbackHistoryWatcherProvider = StreamProvider<BoxEvent>((ref) {
  if (Hive.isBoxOpen(HiveBoxes.playbackHistory)) {
    return Hive.box<PlaybackHistoryEntry>(HiveBoxes.playbackHistory).watch();
  }
  return const Stream.empty();
});

/// Fetches remote `wrapped_editions` schedules from Supabase when available
final wrappedRemoteEditionsProvider =
    FutureProvider<List<WrappedEditionSchedule>>((ref) async {
  return WrappedService.fetchRemoteEditions();
});

/// Shared annual calendar-year eligibility state (identical for every user)
final wrappedEligibilityProvider = Provider<WrappedEligibility>((ref) {
  final referenceTime = ref.watch(wrappedReferenceTimeProvider);
  final forceEligible = ref.watch(wrappedForceEligibleProvider);
  final activeYear = ref.watch(wrappedSelectedEditionYearProvider);
  final remoteEditions =
      ref.watch(wrappedRemoteEditionsProvider).valueOrNull ?? const [];

  return WrappedEligibility.compute(
    currentTime: referenceTime,
    activeYearOverride: activeYear,
    editions: remoteEditions,
    forceEligible: forceEligible,
  );
});

/// Provides the computed [WrappedSummary] based on real account-isolated history
/// and shared annual calendar boundaries, preserving finalized historical editions.
final wrappedSummaryProvider = Provider<WrappedSummary>((ref) {
  final timeframe = ref.watch(wrappedTimeframeProvider);
  final forceSample = ref.watch(wrappedForceSampleProvider);
  final eligibility = ref.watch(wrappedEligibilityProvider);
  final uid = ref.watch(currentAuthUserProvider)?.uid;

  // Automatically recompute when new playback history entries arrive
  ref.watch(playbackHistoryWatcherProvider);

  final activeSchedule = eligibility.activeSchedule;
  final year = activeSchedule.year;

  if (!forceSample && timeframe == 'year') {
    final cached = WrappedService.getCachedReport(uid: uid, year: year);
    if (cached != null && cached.isFinalized) {
      return cached;
    }
  }

  final summary = WrappedService.computeSummary(
    uid: uid,
    timeframe: timeframe,
    targetYear: year,
    startDate: timeframe == 'year' ? activeSchedule.periodStartUtc : null,
    endDate: timeframe == 'year' ? activeSchedule.periodEndUtc : null,
    isPreliminary: timeframe == 'year' ? eligibility.isPreliminary : false,
    isFinalized: timeframe == 'year' ? eligibility.isFinalized : false,
    forceSample: forceSample,
  );

  if (!forceSample && timeframe == 'year' && eligibility.isEligible) {
    unawaited(WrappedService.cacheReport(uid: uid, summary: summary));
    if (uid != null && uid.isNotEmpty) {
      unawaited(
        WrappedService.syncAnnualReport(
          uid: uid,
          year: year,
          localSummary: summary,
        ),
      );
    }
  }

  return summary;
});
