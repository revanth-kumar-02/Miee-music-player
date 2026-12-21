import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../domain/app_release.dart';
import '../../providers/app_update_providers.dart';

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
  final kb = bytes / 1024;
  return '${kb.toStringAsFixed(0)} KB';
}

/// Centered modal overlay host mounted inside `MieeApp.builder` so update
/// notices float cleanly above the current screen with a blurred, dimmed scrim.
///
/// - **Mandatory updates:** Non-dismissible (blocks back button, outside tap,
///   and hides close / Later actions).
/// - **Optional updates:** Dismissible via close icon, `Later`, or outside tap
///   (delegates to `ignoreCurrentUpdate()` so it stays hidden for the session).
class AppUpdateOverlayHost extends ConsumerWidget {
  const AppUpdateOverlayHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateProvider);
    final release = state.latestRelease;
    final shouldShow = release != null &&
        (state.shouldShowUpdateCard || state.isBlockedBelowMinimum);
    if (!shouldShow) return const SizedBox.shrink();

    final isMandatory = state.isMandatory || state.isBlockedBelowMinimum;
    final notifier = ref.read(appUpdateProvider.notifier);
    final media = MediaQuery.of(context);
    final cardWidth = (media.size.width * 0.88).clamp(280.0, 420.0).toDouble();
    final maxSafeHeight = (media.size.height -
            media.padding.vertical -
            media.viewInsets.bottom -
            48.0)
        .clamp(240.0, 680.0)
        .toDouble();

    return PopScope(
      canPop: !isMandatory,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || isMandatory) return;
        notifier.ignoreCurrentUpdate();
      },
      child: Positioned.fill(
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Subtle dark translucent scrim + background blur
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap:
                      isMandatory ? null : () => notifier.ignoreCurrentUpdate(),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: ColoredBox(color: context.colors.scrim),
                  ),
                ),
              ),
              SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: cardWidth,
                        maxHeight: maxSafeHeight,
                      ),
                      child: SingleChildScrollView(
                        child: _UpdateCardSurface(
                          release: release,
                          state: state,
                          isBlocking: state.isBlockedBelowMinimum,
                          isModal: true,
                          onUpdate: () => notifier.downloadAndInstallUpdate(),
                          onCancel: () => notifier.cancelDownload(),
                          onOpenPermissionSettings: () =>
                              notifier.openInstallPermissionSettings(),
                          onRetryInstall: () => notifier.launchDownloadedApk(),
                          onIgnore: isMandatory
                              ? null
                              : () => notifier.ignoreCurrentUpdate(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Inline Miee-branded update card shown when a newer release is available.
class AppUpdateCard extends ConsumerWidget {
  const AppUpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateProvider);
    if (!state.shouldShowUpdateCard) return const SizedBox.shrink();
    final release = state.latestRelease!;
    final notifier = ref.read(appUpdateProvider.notifier);

    return _UpdateCardSurface(
      release: release,
      state: state,
      onUpdate: () => notifier.downloadAndInstallUpdate(),
      onCancel: () => notifier.cancelDownload(),
      onOpenPermissionSettings: () => notifier.openInstallPermissionSettings(),
      onRetryInstall: () => notifier.launchDownloadedApk(),
      onIgnore: state.isMandatory ? null : () => notifier.ignoreCurrentUpdate(),
    );
  }
}

/// Blocking full-screen update gate shown ONLY when the installed versionCode
/// is strictly below `release.minimumSupportedVersion`.
class MandatoryUpdateGate extends ConsumerWidget {
  const MandatoryUpdateGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateProvider);
    final release = state.latestRelease;
    if (release == null) return const SizedBox.shrink();
    final notifier = ref.read(appUpdateProvider.notifier);

    return Scaffold(
      backgroundColor: context.colors.backgroundPrimary,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.marginMobile),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: _UpdateCardSurface(
                release: release,
                state: state,
                isBlocking: true,
                onUpdate: () => notifier.downloadAndInstallUpdate(),
                onCancel: () => notifier.cancelDownload(),
                onOpenPermissionSettings: () =>
                    notifier.openInstallPermissionSettings(),
                onRetryInstall: () => notifier.launchDownloadedApk(),
                onIgnore: null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdateCardSurface extends StatelessWidget {
  final AppRelease release;
  final AppUpdateState state;
  final bool isBlocking;
  final bool isModal;
  final VoidCallback onUpdate;
  final VoidCallback onCancel;
  final VoidCallback onOpenPermissionSettings;
  final VoidCallback onRetryInstall;
  final VoidCallback? onIgnore;

  const _UpdateCardSurface({
    required this.release,
    required this.state,
    required this.onUpdate,
    required this.onCancel,
    required this.onOpenPermissionSettings,
    required this.onRetryInstall,
    required this.onIgnore,
    this.isBlocking = false,
    this.isModal = false,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final isDownloading = state.status == UpdateStatus.downloading;
    final isVerifying = state.status == UpdateStatus.verifying;
    final needsPermission = state.status == UpdateStatus.permissionRequired;
    final installerLaunched = state.status == UpdateStatus.installerLaunched;
    final hasError = state.status == UpdateStatus.error;

    return Semantics(
      container: true,
      label: 'Miee update version ${release.versionName}',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: isModal
              ? context.colors.surfaceElevated
              : context.colors.surfaceCard,
          borderRadius: BorderRadius.circular(isModal ? 24 : 20),
          border: Border.all(
            color: state.isMandatory
                ? context.colors.accentCobalt
                : context.colors.borderSubtle,
            width: state.isMandatory ? 1.5 : 1.0,
          ),
          boxShadow: isModal
              ? [
                  BoxShadow(
                    color: Colors.black
                        .withValues(alpha: context.isDarkMode ? 0.45 : 0.14),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header: Miee badge + version tag + optional close icon
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: context.colors.accentCobalt,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.graphic_eq_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isBlocking
                            ? 'Update required'
                            : 'Miee ${release.versionName} is ready',
                        style: (textTheme.titleMedium ?? const TextStyle())
                            .copyWith(
                          color: context.colors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Build ${release.versionCode} · ${_formatBytes(release.fileSize)}'
                        '${state.isMandatory ? ' · Required' : ' · Optional'}',
                        style: (textTheme.labelSmall ?? const TextStyle())
                            .copyWith(
                          color: state.isMandatory
                              ? context.colors.accentTint
                              : context.colors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isModal && onIgnore != null)
                  IconButton(
                    tooltip: 'Close',
                    onPressed: onIgnore,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: context.colors.textSecondary,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            Text(
              isBlocking
                  ? 'This version of Miee is no longer supported. Update to continue listening with your library intact.'
                  : 'Install the latest release in place — your library, playlists, and sign-in stay untouched.',
              style: (textTheme.bodyMedium ?? const TextStyle()).copyWith(
                color: context.colors.textSecondary,
                fontSize: 14,
                height: 1.4,
              ),
            ),

            if (release.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              ...(isModal ? release.releaseNotes : release.releaseNotes.take(5))
                  .map(
                (note) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: context.colors.accentTint,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          note,
                          style: (textTheme.bodySmall ?? const TextStyle())
                              .copyWith(
                            color: context.colors.textPrimary,
                            fontSize: 13.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],

            if (isDownloading || isVerifying) ...[
              const SizedBox(height: AppSpacing.md),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: isVerifying ? null : state.downloadProgress,
                  minHeight: 6,
                  backgroundColor: context.colors.surfaceInput,
                  color: context.colors.accentCobalt,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                isVerifying
                    ? 'Verifying APK checksum and signature…'
                    : '${(state.downloadProgress * 100).round()}% · '
                        '${_formatBytes(state.receivedBytes)} / ${_formatBytes(state.totalBytes)}',
                style: (textTheme.labelSmall ?? const TextStyle()).copyWith(
                  color: context.colors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],

            if (installerLaunched) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'Confirm the update in the Android installer to finish upgrading.',
                style: (textTheme.labelSmall ?? const TextStyle()).copyWith(
                  color: context.colors.accentTint,
                  fontSize: 13,
                ),
              ),
            ],

            if ((hasError || needsPermission) &&
                state.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                state.errorMessage!,
                style: (textTheme.labelSmall ?? const TextStyle()).copyWith(
                  color: context.colors.error,
                  fontSize: 13,
                ),
              ),
            ],

            const SizedBox(height: AppSpacing.lg),

            // Actions
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                if (isDownloading)
                  OutlinedButton(
                    onPressed: onCancel,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: context.colors.textSecondary,
                      side: BorderSide(color: context.colors.borderSubtle),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Cancel'),
                  )
                else if (needsPermission) ...[
                  ElevatedButton(
                    onPressed: onOpenPermissionSettings,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: context.colors.accentCobalt,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Allow installs'),
                  ),
                  TextButton(
                    onPressed: onRetryInstall,
                    child: Text(
                      'Continue',
                      style: TextStyle(color: context.colors.accentTint),
                    ),
                  ),
                ] else ...[
                  ElevatedButton(
                    onPressed: isVerifying ? null : onUpdate,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: context.colors.accentCobalt,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xl,
                        vertical: 12,
                      ),
                    ),
                    child: Text(
                      hasError
                          ? 'Retry update'
                          : installerLaunched
                              ? 'Open installer'
                              : 'Update',
                    ),
                  ),
                  if (onIgnore != null)
                    TextButton(
                      onPressed: onIgnore,
                      style: TextButton.styleFrom(
                        foregroundColor: context.colors.textSecondary,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(isModal ? 'Later' : 'Ignore'),
                    ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
