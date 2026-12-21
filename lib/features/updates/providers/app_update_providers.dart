import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_update_platform_bridge.dart';
import '../data/app_update_repository.dart';
import '../domain/app_release.dart';

final appUpdatePlatformBridgeProvider = Provider<AppUpdatePlatformBridge>(
  (ref) => AppUpdatePlatformBridge(),
);

final appUpdateRepositoryProvider = Provider<AppUpdateRepository>(
  (ref) => AppUpdateRepository(),
);

final appUpdateProvider =
    StateNotifierProvider<AppUpdateNotifier, AppUpdateState>(
  (ref) => AppUpdateNotifier(
    repository: ref.watch(appUpdateRepositoryProvider),
    bridge: ref.watch(appUpdatePlatformBridgeProvider),
  ),
);

/// Manages session-scoped update detection, dismissal persistence, APK
/// download progress, integrity verification, and Android installer launch.
class AppUpdateNotifier extends StateNotifier<AppUpdateState> {
  final AppUpdateRepository _repository;
  final AppUpdatePlatformBridge _bridge;

  CancelToken? _downloadCancelToken;
  bool _checkInFlight = false;
  bool _downloadInFlight = false;

  AppUpdateNotifier({
    required AppUpdateRepository repository,
    required AppUpdatePlatformBridge bridge,
  })  : _repository = repository,
        _bridge = bridge,
        super(
          AppUpdateState(
            dismissedVersionCode: repository.getDismissedVersionCode(),
          ),
        );

  /// Checks Supabase for the active release without interrupting playback or
  /// blocking startup. Avoids repeated requests within the same session unless
  /// [force] is `true`.
  Future<void> checkForUpdates({bool force = false}) async {
    if (_checkInFlight) return;
    if (!force && state.checkedThisSession) return;

    _checkInFlight = true;
    final installed = state.installedVersion ?? await _bridge.getAppVersion();
    final dismissed = _repository.getDismissedVersionCode();

    state = state.copyWith(
      status: UpdateStatus.checking,
      installedVersion: installed,
      dismissedVersionCode: dismissed,
      clearError: true,
    );

    try {
      final release = await _repository.fetchActiveRelease(useCache: !force);
      final availability = evaluateUpdateAvailability(
        installedVersionCode: installed.versionCode,
        release: release,
      );

      // Clear stale dismissal when a newer release arrives.
      int? effectiveDismissed = dismissed;
      if (release != null &&
          dismissed != null &&
          release.versionCode > dismissed) {
        effectiveDismissed = null;
        await _repository.clearDismissedVersionCode();
      }

      if (!mounted) return;
      state = state.copyWith(
        status: availability == UpdateAvailability.upToDate
            ? UpdateStatus.upToDate
            : UpdateStatus.available,
        availability: availability,
        installedVersion: installed,
        latestRelease: release,
        clearLatestRelease: release == null,
        dismissedVersionCode: effectiveDismissed,
        clearDismissed: effectiveDismissed == null,
        checkedThisSession: true,
        clearError: true,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        status: UpdateStatus.error,
        installedVersion: installed,
        checkedThisSession: true,
        errorMessage: 'Unable to check for updates right now.',
      );
    } finally {
      _checkInFlight = false;
    }
  }

  /// Dismisses an optional update card for the current release version.
  /// Mandatory and minimum-version-blocked updates cannot be ignored.
  Future<void> ignoreCurrentUpdate() async {
    final release = state.latestRelease;
    if (release == null || state.isMandatory) return;
    await _repository.saveDismissedVersionCode(release.versionCode);
    if (!mounted) return;
    state = state.copyWith(dismissedVersionCode: release.versionCode);
  }

  /// Starts downloading, verifies SHA-256 + package identity + signing cert,
  /// and launches Android's package installer.
  Future<void> downloadAndInstallUpdate() async {
    final release = state.latestRelease;
    if (release == null || !state.hasUpdate) return;
    if (_downloadInFlight) return;

    _downloadInFlight = true;
    final cancelToken = CancelToken();
    _downloadCancelToken = cancelToken;

    state = state.copyWith(
      status: UpdateStatus.downloading,
      downloadProgress: 0.0,
      receivedBytes: 0,
      totalBytes: release.fileSize,
      clearError: true,
    );

    try {
      final apkFile = await _repository.downloadAndVerifyApk(
        release: release,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (!mounted) return;
          final pct = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
          state = state.copyWith(
            status: UpdateStatus.downloading,
            receivedBytes: received,
            totalBytes: total,
            downloadProgress: pct,
          );
        },
      );

      if (!mounted || cancelToken.isCancelled) return;
      state = state.copyWith(
        status: UpdateStatus.verifying,
        downloadProgress: 1.0,
        downloadedApkPath: apkFile.path,
      );

      final verifyResult = await _bridge.verifyApk(apkFile.path);
      if (!mounted) return;
      if (!verifyResult.valid) {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorMessage: verifyResult.message ?? 'APK verification failed.',
        );
        return;
      }

      final canInstall = await _bridge.canRequestPackageInstalls();
      if (!mounted) return;
      if (!canInstall) {
        state = state.copyWith(
          status: UpdateStatus.permissionRequired,
          downloadedApkPath: apkFile.path,
          errorMessage:
              'Allow "Install unknown apps" for Miee to complete the update.',
        );
        return;
      }

      final installResult = await _bridge.installApk(apkFile.path);
      if (!mounted) return;
      if (installResult.launched) {
        state = state.copyWith(
          status: UpdateStatus.installerLaunched,
          downloadedApkPath: apkFile.path,
          clearError: true,
        );
      } else {
        state = state.copyWith(
          status: installResult.code == 'PERMISSION_REQUIRED'
              ? UpdateStatus.permissionRequired
              : UpdateStatus.error,
          errorMessage: installResult.message,
        );
      }
    } on AppUpdateDownloadException catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: e.userMessage,
      );
    } on DioException catch (e) {
      if (!mounted) return;
      if (e.type == DioExceptionType.cancel) {
        state = state.copyWith(
          status: UpdateStatus.available,
          downloadProgress: 0.0,
          receivedBytes: 0,
          clearError: true,
        );
      } else {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorMessage: 'Download interrupted. Please check your connection.',
        );
      }
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: e.toString().replaceFirst('Bad state: ', ''),
      );
    } finally {
      if (identical(_downloadCancelToken, cancelToken)) {
        _downloadCancelToken = null;
      }
      _downloadInFlight = false;
    }
  }

  /// Launches installer for an already-downloaded and verified APK (e.g. after
  /// returning from Android's install-unknown-apps Settings screen).
  Future<void> launchDownloadedApk() async {
    final path = state.downloadedApkPath;
    if (path == null || path.isEmpty) {
      await downloadAndInstallUpdate();
      return;
    }
    final canInstall = await _bridge.canRequestPackageInstalls();
    if (!mounted) return;
    if (!canInstall) {
      state = state.copyWith(
        status: UpdateStatus.permissionRequired,
        errorMessage:
            'Allow "Install unknown apps" for Miee to complete the update.',
      );
      return;
    }
    final result = await _bridge.installApk(path);
    if (!mounted) return;
    state = state.copyWith(
      status: result.launched
          ? UpdateStatus.installerLaunched
          : UpdateStatus.error,
      errorMessage: result.launched ? null : result.message,
      clearError: result.launched,
    );
  }

  Future<void> openInstallPermissionSettings() async {
    await _bridge.openInstallPermissionSettings();
  }

  void cancelDownload() {
    _downloadCancelToken?.cancel('Cancelled by user');
    _downloadCancelToken = null;
    if (!mounted) return;
    state = state.copyWith(
      status: state.hasUpdate ? UpdateStatus.available : UpdateStatus.idle,
      downloadProgress: 0.0,
      receivedBytes: 0,
      clearError: true,
    );
  }

  @override
  void dispose() {
    _downloadCancelToken?.cancel('Notifier disposed');
    super.dispose();
  }
}
