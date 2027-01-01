import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../domain/app_release.dart';
import '../../providers/app_update_providers.dart';

String _formatBytes(int bytes) {
  if (bytes <= 0) return '';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
  final kb = bytes / 1024;
  return '${kb.toStringAsFixed(0)} KB';
}

/// Parses an actual release-note string into an optional `(title, detail)` pair
/// without inventing copy.
({String title, String? detail}) _splitReleaseNote(String raw) {
  final cleaned = raw.trim();
  for (final sep in [' — ', ' - ', ': ']) {
    final idx = cleaned.indexOf(sep);
    if (idx > 0 && idx < cleaned.length - sep.length) {
      return (
        title: cleaned.substring(0, idx).trim(),
        detail: cleaned.substring(idx + sep.length).trim(),
      );
    }
  }
  return (title: cleaned, detail: null);
}

IconData _iconForReleaseNote(String note, int index) {
  final lower = note.toLowerCase();
  if (lower.contains('lyric') || lower.contains('sync')) {
    return Icons.music_note_rounded;
  }
  if (lower.contains('discover') ||
      lower.contains('recommend') ||
      lower.contains('radio') ||
      lower.contains('mix')) {
    return Icons.auto_awesome_rounded;
  }
  if (lower.contains('play') ||
      lower.contains('audio') ||
      lower.contains('queue') ||
      lower.contains('wave')) {
    return Icons.layers_rounded;
  }
  if (lower.contains('security') ||
      lower.contains('auth') ||
      lower.contains('privacy')) {
    return Icons.verified_user_outlined;
  }
  if (lower.contains('fix') ||
      lower.contains('bug') ||
      lower.contains('crash')) {
    return Icons.check_circle_outline_rounded;
  }
  const fallbacks = [
    Icons.music_note_rounded,
    Icons.auto_awesome_rounded,
    Icons.layers_rounded,
  ];
  return fallbacks[index % fallbacks.length];
}

/// Native bottom-sheet modal overlay host mounted once inside `MieeApp.builder`.
///
/// - **Optional updates:** Appears only once the Home Screen is ready
///   ([isHomeReady] == `true`), never over the splash or auth screens.
///   Dismissible via drag handle, outside tap, back gesture, or `Maybe later`.
/// - **Mandatory / minimum-version-blocked updates:** Enforced regardless of
///   route and strictly non-dismissible (no drag handle, no `Maybe later`).
class AppUpdateOverlayHost extends ConsumerWidget {
  final bool isHomeReady;

  const AppUpdateOverlayHost({
    super.key,
    this.isHomeReady = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateProvider);
    final release = state.latestRelease;
    final isMandatory = state.isMandatory || state.isBlockedBelowMinimum;
    final shouldShow = release != null &&
        (state.isBlockedBelowMinimum ||
            (state.shouldShowUpdateCard && (isMandatory || isHomeReady)));
    if (!shouldShow) return const SizedBox.shrink();

    final notifier = ref.read(appUpdateProvider.notifier);
    final media = MediaQuery.of(context);
    final maxSheetHeight =
        (media.size.height - media.padding.top - 48.0).clamp(280.0, 640.0);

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
            alignment: Alignment.bottomCenter,
            children: [
              // Natural dimmed scrim over Home Screen
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap:
                      isMandatory ? null : () => notifier.ignoreCurrentUpdate(),
                  child: ColoredBox(
                    color: Colors.black.withValues(
                      alpha: context.isDarkMode ? 0.62 : 0.42,
                    ),
                  ),
                ),
              ),
              // Rounded bottom sheet
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 520,
                  maxHeight: maxSheetHeight,
                ),
                child: _UpdateBottomSheetSurface(
                  release: release,
                  state: state,
                  isBlocking: state.isBlockedBelowMinimum,
                  isMandatory: isMandatory,
                  onUpdate: () => notifier.downloadAndInstallUpdate(),
                  onCancel: () => notifier.cancelDownload(),
                  onOpenPermissionSettings: () =>
                      notifier.openInstallPermissionSettings(),
                  onRetryInstall: () => notifier.launchDownloadedApk(),
                  onIgnore:
                      isMandatory ? null : () => notifier.ignoreCurrentUpdate(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Inline Miee-branded update card shown in Settings when a release exists.
class AppUpdateCard extends ConsumerWidget {
  const AppUpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateProvider);
    if (!state.shouldShowUpdateCard) return const SizedBox.shrink();
    final release = state.latestRelease!;
    final notifier = ref.read(appUpdateProvider.notifier);

    return _UpdateBottomSheetSurface(
      release: release,
      state: state,
      isBlocking: state.isBlockedBelowMinimum,
      isMandatory: state.isMandatory,
      isBottomSheet: false,
      onUpdate: () => notifier.downloadAndInstallUpdate(),
      onCancel: () => notifier.cancelDownload(),
      onOpenPermissionSettings: () => notifier.openInstallPermissionSettings(),
      onRetryInstall: () => notifier.launchDownloadedApk(),
      onIgnore: state.isMandatory ? null : () => notifier.ignoreCurrentUpdate(),
    );
  }
}

/// Blocking full-screen update gate used when installed `versionCode` is
/// strictly below `release.minimumSupportedVersion`.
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
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: _UpdateBottomSheetSurface(
              release: release,
              state: state,
              isBlocking: true,
              isMandatory: true,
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
    );
  }
}

class _UpdateBottomSheetSurface extends StatelessWidget {
  final AppRelease release;
  final AppUpdateState state;
  final bool isBlocking;
  final bool isMandatory;
  final bool isBottomSheet;
  final VoidCallback onUpdate;
  final VoidCallback onCancel;
  final VoidCallback onOpenPermissionSettings;
  final VoidCallback onRetryInstall;
  final VoidCallback? onIgnore;

  const _UpdateBottomSheetSurface({
    required this.release,
    required this.state,
    required this.onUpdate,
    required this.onCancel,
    required this.onOpenPermissionSettings,
    required this.onRetryInstall,
    required this.onIgnore,
    this.isBlocking = false,
    this.isMandatory = false,
    this.isBottomSheet = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = context.isDarkMode;
    final textTheme = Theme.of(context).textTheme;

    final isDownloading = state.status == UpdateStatus.downloading;
    final isVerifying = state.status == UpdateStatus.verifying;
    final needsPermission = state.status == UpdateStatus.permissionRequired;
    final readyToInstall = state.status == UpdateStatus.readyToInstall;
    final installerLaunched = state.status == UpdateStatus.installerLaunched;
    final hasError = state.status == UpdateStatus.error;

    final sizeLabel = _formatBytes(release.fileSize);
    final sheetColor = isDark ? c.surfaceElevated : c.surfaceCard;
    final iconTileBg = isDark ? const Color(0xFF1F2330) : c.surfaceInput;
    final versionLabel = release.versionName.startsWith('v')
        ? release.versionName
        : 'v${release.versionName}';

    final String primaryButtonText;
    if (hasError) {
      primaryButtonText = 'Retry update';
    } else if (readyToInstall || installerLaunched) {
      primaryButtonText = 'Install update';
    } else if (sizeLabel.isNotEmpty) {
      primaryButtonText = 'Update now ($sizeLabel)';
    } else {
      primaryButtonText = 'Update now';
    }

    return Semantics(
      container: true,
      label: 'Miee update $versionLabel',
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: sheetColor,
          borderRadius: isBottomSheet
              ? const BorderRadius.vertical(top: Radius.circular(28))
              : BorderRadius.circular(20),
          border: isBottomSheet
              ? Border(
                  top: BorderSide(color: c.borderSubtle.withValues(alpha: 0.7)),
                )
              : Border.all(color: c.borderSubtle),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              24,
              isBottomSheet ? 12 : 20,
              24,
              isBottomSheet ? 20 : 20,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Subtle drag handle only when optional dismissal is permitted
                if (isBottomSheet && !isMandatory) ...[
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.textSecondary.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                ] else if (isBottomSheet) ...[
                  const SizedBox(height: 8),
                ],

                // Header: Real Miee app icon + "Miee vX.Y.Z" + "Update available"
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.asset(
                        'assets/logo/miee_launcher_512.png',
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white : c.accentCobalt,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.graphic_eq_rounded,
                            color: isDark ? c.accentCobalt : Colors.white,
                            size: 26,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RichText(
                            text: TextSpan(
                              style:
                                  (textTheme.titleMedium ?? const TextStyle())
                                      .copyWith(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                              ),
                              children: [
                                TextSpan(
                                  text: 'Miee ',
                                  style: TextStyle(color: c.textPrimary),
                                ),
                                TextSpan(
                                  text: versionLabel,
                                  style: TextStyle(color: c.accentCobalt),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isBlocking || isMandatory
                                ? 'Update required'
                                : 'Update available',
                            style: (textTheme.bodySmall ?? const TextStyle())
                                .copyWith(
                              color: c.textSecondary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),

                // Approved Headline with circular cobalt dot
                RichText(
                  text: TextSpan(
                    style:
                        (textTheme.headlineSmall ?? const TextStyle()).copyWith(
                      color: c.textPrimary,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                      height: 1.15,
                    ),
                    children: [
                      TextSpan(
                        text: isBlocking
                            ? 'Update to keep listening'
                            : 'Miee just got better',
                      ),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.baseline,
                        baseline: TextBaseline.alphabetic,
                        child: Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.only(left: 1.5, bottom: 1.0),
                          decoration: BoxDecoration(
                            color: c.accentCobalt,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Actual release notes from update metadata (no fabricated copy)
                if (release.releaseNotes.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  for (var i = 0;
                      i < release.releaseNotes.take(4).length;
                      i++) ...[
                    _ReleaseHighlightRow(
                      icon: _iconForReleaseNote(release.releaseNotes[i], i),
                      iconBackground: iconTileBg,
                      iconColor: c.textPrimary,
                      titleColor: c.textPrimary,
                      detailColor: c.textSecondary,
                      note: _splitReleaseNote(release.releaseNotes[i]),
                    ),
                    if (i < release.releaseNotes.take(4).length - 1)
                      const SizedBox(height: 14),
                  ],
                ],

                // Downloading / Verifying restrained progress indicator
                if (isDownloading || isVerifying) ...[
                  const SizedBox(height: 20),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: isVerifying ? null : state.downloadProgress,
                      minHeight: 5,
                      backgroundColor: iconTileBg,
                      color: c.accentCobalt,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isVerifying
                        ? 'Preparing installation…'
                        : '${(state.downloadProgress * 100).round()}% · '
                            '${_formatBytes(state.receivedBytes)} of ${_formatBytes(state.totalBytes)}',
                    style: (textTheme.bodySmall ?? const TextStyle()).copyWith(
                      color: c.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                ],

                // Download complete / installer launched message
                if (installerLaunched || readyToInstall) ...[
                  const SizedBox(height: 16),
                  Text(
                    readyToInstall
                        ? 'Download complete. Ready to install.'
                        : 'Confirm the update in the Android installer to finish.',
                    style: (textTheme.bodySmall ?? const TextStyle()).copyWith(
                      color: c.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],

                // Concise error / permission message
                if ((hasError || needsPermission) &&
                    state.errorMessage != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    state.errorMessage!,
                    style: (textTheme.bodySmall ?? const TextStyle()).copyWith(
                      color: c.error,
                      fontSize: 13,
                    ),
                  ),
                ],

                const SizedBox(height: 24),

                // Primary action button (full-width cobalt pill)
                if (isDownloading)
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: OutlinedButton(
                      onPressed: onCancel,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.textPrimary,
                        side: BorderSide(color: c.borderSubtle),
                        shape: const StadiumBorder(),
                      ),
                      child: const Text(
                        'Cancel download',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                else if (needsPermission) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: onOpenPermissionSettings,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: c.accentCobalt,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                      ),
                      child: const Text(
                        'Allow installs',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: onRetryInstall,
                      child: Text(
                        'Continue to install',
                        style: TextStyle(
                          color: c.textSecondary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: isVerifying
                          ? null
                          : (readyToInstall || installerLaunched)
                              ? onRetryInstall
                              : onUpdate,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: c.accentCobalt,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor:
                            c.accentCobalt.withValues(alpha: 0.45),
                        disabledForegroundColor: Colors.white70,
                        elevation: 0,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        primaryButtonText,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  if (onIgnore != null && !isMandatory) ...[
                    const SizedBox(height: 6),
                    Center(
                      child: TextButton(
                        onPressed: onIgnore,
                        style: TextButton.styleFrom(
                          foregroundColor: c.textSecondary,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.lg,
                            vertical: 10,
                          ),
                        ),
                        child: const Text(
                          'Maybe later',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReleaseHighlightRow extends StatelessWidget {
  final IconData icon;
  final Color iconBackground;
  final Color iconColor;
  final Color titleColor;
  final Color detailColor;
  final ({String title, String? detail}) note;

  const _ReleaseHighlightRow({
    required this.icon,
    required this.iconBackground,
    required this.iconColor,
    required this.titleColor,
    required this.detailColor,
    required this.note,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: iconBackground,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: iconColor, size: 20),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                note.title,
                style: TextStyle(
                  color: titleColor,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
              if (note.detail != null && note.detail!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  note.detail!,
                  style: TextStyle(
                    color: detailColor,
                    fontSize: 13,
                    height: 1.25,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
