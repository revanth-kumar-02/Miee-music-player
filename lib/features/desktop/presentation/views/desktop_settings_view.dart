import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/providers.dart';
import '../../../../shared/widgets/profile_avatar.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../auth/providers/auth_providers.dart';
import '../../../library/providers/library_providers.dart';
import '../../../media/providers/media_providers.dart';
import '../../../profile/data/profile_image_service.dart';
import '../../../profile/presentation/profile_controller.dart';
import '../../../profile/providers/profile_providers.dart';
import '../../../settings/presentation/settings_controller.dart';
import '../../../sleep_timer/presentation/sleep_timer_sheet.dart';

/// Midnight Velvet Settings workspace tailored for Windows/Desktop.
class DesktopSettingsView extends ConsumerStatefulWidget {
  final VoidCallback? onOpenCatalog;

  const DesktopSettingsView({
    super.key,
    this.onOpenCatalog,
  });

  @override
  ConsumerState<DesktopSettingsView> createState() =>
      _DesktopSettingsViewState();
}

class _DesktopSettingsViewState extends ConsumerState<DesktopSettingsView> {
  String _artworkCacheSize = 'Calculating...';
  String _databaseSize = 'Calculating...';
  bool _isRescanning = false;
  bool _isSigningOut = false;
  bool _isUpdatingAvatar = false;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    final cacheBytes = await _calculateCacheSize();
    final dbBytes = await _calculateDatabaseSize();
    if (!mounted) return;
    setState(() {
      _artworkCacheSize = _formatBytes(cacheBytes);
      _databaseSize = _formatBytes(dbBytes);
    });
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0.00 KB';
    const suffixes = ['B', 'KB', 'MB', 'GB'];
    var i = (log(bytes) / log(1024)).floor();
    if (i >= suffixes.length) i = suffixes.length - 1;
    return '${(bytes / pow(1024, i)).toStringAsFixed(2)} ${suffixes[i]}';
  }

  Future<int> _calculateCacheSize() async {
    if (kIsWeb) return 0;
    var total = 0;
    try {
      final docDir = await getApplicationDocumentsDirectory();
      final artDir = Directory('${docDir.path}/artwork_cache');
      if (await artDir.exists()) {
        await for (final file
            in artDir.list(recursive: true, followLinks: false)) {
          if (file is File) {
            total += await file.length();
          }
        }
      }
    } catch (_) {}
    return total;
  }

  Future<int> _calculateDatabaseSize() async {
    if (kIsWeb) return 0;
    var total = 0;
    try {
      final docDir = await getApplicationDocumentsDirectory();
      if (await docDir.exists()) {
        await for (final file
            in docDir.list(recursive: false, followLinks: false)) {
          if (file is File && file.path.endsWith('.hive')) {
            total += await file.length();
          }
        }
      }
    } catch (_) {}
    return total;
  }

  Future<void> _rescanLibrary() async {
    if (_isRescanning) return;
    setState(() => _isRescanning = true);
    try {
      await ref
          .read(mediaLibraryServiceProvider.notifier)
          .scanDevice(forceRefresh: true);
      final now = DateTime.now();
      final stamp =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      await ref
          .read(settingsControllerProvider.notifier)
          .updateLastScanTime(stamp);
      await _loadStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Local library scan completed.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Library scan failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isRescanning = false);
    }
  }

  Future<void> _clearArtworkCache() async {
    try {
      final docDir = await getApplicationDocumentsDirectory();
      final artDir = Directory('${docDir.path}/artwork_cache');
      if (await artDir.exists()) {
        await for (final file
            in artDir.list(recursive: true, followLinks: false)) {
          if (file is File) {
            try {
              await file.delete();
            } catch (_) {}
          }
        }
      }
      await _loadStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Artwork cache cleared.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to clear cache: $e')),
        );
      }
    }
  }

  Future<void> _pickDesktopAvatar() async {
    if (_isUpdatingAvatar) return;
    setState(() => _isUpdatingAvatar = true);
    try {
      final result = await ProfileImageService.selectAndCropProfilePicture(
        context: context,
        ref: ref,
        source: ImageSource.gallery,
      );
      if (!mounted) return;
      if (result.isSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile photo updated successfully.')),
        );
      } else if (result.errorMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.errorMessage!),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update profile photo: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isUpdatingAvatar = false);
    }
  }

  Future<void> _removeDesktopAvatar() async {
    if (_isUpdatingAvatar) return;
    setState(() => _isUpdatingAvatar = true);
    try {
      final removed = await ProfileImageService.removeProfilePicture(ref);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            removed
                ? 'Profile photo removed.'
                : 'Failed to remove profile photo. Please try again.',
          ),
          backgroundColor: removed ? null : Colors.redAccent,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to remove profile photo: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isUpdatingAvatar = false);
    }
  }

  Future<void> _handleSignOut() async {
    if (_isSigningOut) return;
    setState(() => _isSigningOut = true);
    try {
      try {
        await ref.read(playerControllerProvider.notifier).stop();
      } catch (_) {}
      await ref.read(authControllerProvider.notifier).signOut();
      if (mounted) {
        try {
          context.go('/login');
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to disconnect session: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSigningOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsControllerProvider);
    final settingsNotifier = ref.read(settingsControllerProvider.notifier);
    final mediaState = ref.watch(mediaLibraryServiceProvider);
    final searchHistoryCount = ref.watch(searchHistoryProvider).length;
    final authUser = ref.watch(currentAuthUserProvider);
    final cloudProfile = ref.watch(currentUserProfileProvider);
    final localProfile = ref.watch(profileProvider);
    final isGuest = ref.watch(guestModeProvider) || authUser == null;
    final resolvedAvatarUrl = ProfileImageService.pickPreferredAvatarReference(
      isGuest: isGuest,
      cloudAvatarUrl: cloudProfile?.avatarUrl,
      localProfilePicturePath: localProfile.profilePicturePath,
      authPhotoUrl: authUser?.photoUrl,
    );
    final hasCustomAvatar =
        resolvedAvatarUrl != null && resolvedAvatarUrl.isNotEmpty;

    final displayName = isGuest
        ? 'Guest Session'
        : (cloudProfile?.displayName.trim().isNotEmpty ?? false)
            ? cloudProfile!.displayName
            : (authUser.email.isNotEmpty
                ? authUser.email.split('@').first
                : 'Miee Listener');

    return Container(
      color: MidnightVelvetTokens.canvasBase,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'STUDIO SETTINGS',
              style: MidnightVelvetTokens.fontLabelSmall.copyWith(
                color: MidnightVelvetTokens.amberChampagne,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Audio Pipeline, Library & Session Controls',
              style: MidnightVelvetTokens.fontDisplayMedium,
            ),
            const SizedBox(height: 24),

            // 1. Account Card
            _buildSectionCard(
              title: 'ACCOUNT & SESSION',
              children: [
                Row(
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        ProfileAvatar(
                          imageUrl: isGuest ? null : resolvedAvatarUrl,
                          size: 44,
                          fallbackInitials: displayName,
                          borderColor: MidnightVelvetTokens.amberChampagne
                              .withValues(alpha: 0.4),
                          borderWidth: 1.5,
                          onTap: isGuest || _isUpdatingAvatar
                              ? null
                              : _pickDesktopAvatar,
                        ),
                        if (_isUpdatingAvatar)
                          Container(
                            width: 44,
                            height: 44,
                            decoration: const BoxDecoration(
                              color: Colors.black45,
                              shape: BoxShape.circle,
                            ),
                            padding: const EdgeInsets.all(11),
                            child: const CircularProgressIndicator(
                              strokeWidth: 2,
                              color: MidnightVelvetTokens.amberChampagne,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName,
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: MidnightVelvetTokens.textDisplay,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isGuest
                                ? 'Local guest mode'
                                : (authUser.email.isNotEmpty
                                    ? authUser.email
                                    : 'Authenticated'),
                            style: MidnightVelvetTokens.fontBodyMedium
                                .copyWith(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    if (!isGuest) ...[
                      PopupMenuButton<String>(
                        enabled: !_isUpdatingAvatar,
                        tooltip: 'Profile photo options',
                        color: MidnightVelvetTokens.surfaceElevated,
                        onSelected: (value) {
                          if (value == 'pick') {
                            _pickDesktopAvatar();
                          } else if (value == 'remove') {
                            _removeDesktopAvatar();
                          }
                        },
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            value: 'pick',
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.photo_library_outlined,
                                  size: 16,
                                  color: MidnightVelvetTokens.textDisplay,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  hasCustomAvatar
                                      ? 'Replace Photo'
                                      : 'Choose Photo',
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: MidnightVelvetTokens.textDisplay,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (hasCustomAvatar)
                            PopupMenuItem(
                              value: 'remove',
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 16,
                                    color: Colors.redAccent,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Remove Photo',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      color: Colors.redAccent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color:
                                  MidnightVelvetTokens.hairlineRimHighlight,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.camera_alt_outlined,
                                size: 15,
                                color: MidnightVelvetTokens.amberChampagne,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                hasCustomAvatar ? 'Edit Photo' : 'Add Photo',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: MidnightVelvetTokens.textDisplay,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: MidnightVelvetTokens.textDisplay,
                        side: const BorderSide(
                          color: MidnightVelvetTokens.hairlineRimHighlight,
                        ),
                      ),
                      onPressed: _isSigningOut ? null : _handleSignOut,
                      icon: const Icon(Icons.logout_rounded, size: 16),
                      label: Text(isGuest ? 'Sign In' : 'Disconnect Session'),
                    ),
                  ],
                ),
              ],
            ),

            const SizedBox(height: 18),

            // 2. Playback Settings
            _buildSectionCard(
              title: 'PLAYBACK & QUEUE',
              children: [
                _buildSwitchTile(
                  title: 'Resume Playback on Launch',
                  subtitle: 'Restore active queue snapshot when desktop starts',
                  value: settings.resumePlayback,
                  onChanged: settingsNotifier.updateResumePlayback,
                ),
                _buildSwitchTile(
                  title: 'Gapless Playback',
                  subtitle: 'Transition cleanly between sequential tracks',
                  value: settings.gaplessPlayback,
                  onChanged: settingsNotifier.updateGaplessPlayback,
                ),
                _buildSwitchTile(
                  title: 'Default Shuffle',
                  subtitle: 'Start new album or playlist queues shuffled',
                  value: settings.defaultShuffle,
                  onChanged: settingsNotifier.updateDefaultShuffle,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Playback Speed',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: MidnightVelvetTokens.textDisplay,
                              ),
                            ),
                            Text(
                              'Current tempo multiplier: ${settings.playbackSpeed.toStringAsFixed(2)}x',
                              style: MidnightVelvetTokens.fontBodyMedium
                                  .copyWith(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      DropdownButton<double>(
                        value: [0.75, 1.0, 1.25, 1.5]
                                .contains(settings.playbackSpeed)
                            ? settings.playbackSpeed
                            : 1.0,
                        dropdownColor: MidnightVelvetTokens.surfaceElevated,
                        style: GoogleFonts.inter(
                          color: MidnightVelvetTokens.textDisplay,
                          fontSize: 13,
                        ),
                        underline: const SizedBox.shrink(),
                        items: const [0.75, 1.0, 1.25, 1.5]
                            .map((s) => DropdownMenuItem<double>(
                                  value: s,
                                  child: Text('${s}x'),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            settingsNotifier.updatePlaybackSpeed(v);
                          }
                        },
                      ),
                    ],
                  ),
                ),
                _buildActionTile(
                  icon: Icons.bedtime_outlined,
                  title: 'Sleep Timer',
                  subtitle: 'Schedule automatic playback fade-out',
                  actionLabel: 'Configure',
                  onTap: () {
                    try {
                      SleepTimerSheet.show(context);
                    } catch (_) {}
                  },
                ),
              ],
            ),

            const SizedBox(height: 18),

            // 3. Desktop Local Library
            _buildSectionCard(
              title: 'LOCAL MUSIC LIBRARY',
              children: [
                _buildActionTile(
                  icon: Icons.folder_copy_outlined,
                  title: 'Indexed Windows Audio Folders',
                  subtitle:
                      '${mediaState.songs.length} tracks • ${mediaState.albums.length} albums • ${mediaState.folders.length} folders'
                      '${settings.lastScanTime != null ? ' (Last scan: ${settings.lastScanTime})' : ''}',
                  actionLabel: _isRescanning ? 'Scanning...' : 'Rescan Now',
                  onTap: _isRescanning ? null : _rescanLibrary,
                ),
                if (widget.onOpenCatalog != null)
                  _buildActionTile(
                    icon: Icons.grid_view_rounded,
                    title: 'Open Studio Catalog',
                    subtitle: 'Manage folders, inspect tracks, albums, and artists',
                    actionLabel: 'Open',
                    onTap: widget.onOpenCatalog,
                  ),
              ],
            ),

            const SizedBox(height: 18),

            // 4. Storage & History
            _buildSectionCard(
              title: 'STORAGE & HISTORY',
              children: [
                _buildActionTile(
                  icon: Icons.image_outlined,
                  title: 'Artwork Disk Cache',
                  subtitle: 'Currently using $_artworkCacheSize',
                  actionLabel: 'Clear',
                  onTap: _clearArtworkCache,
                ),
                _buildActionTile(
                  icon: Icons.storage_rounded,
                  title: 'Local Hive Database',
                  subtitle: 'Database files size: $_databaseSize',
                  actionLabel: 'Refresh',
                  onTap: _loadStats,
                ),
                _buildActionTile(
                  icon: Icons.history_rounded,
                  title: 'Search History',
                  subtitle: '$searchHistoryCount saved queries',
                  actionLabel: 'Clear',
                  onTap: searchHistoryCount == 0
                      ? null
                      : () async {
                          await ref
                              .read(searchHistoryProvider.notifier)
                              .clearAll();
                        },
                ),
              ],
            ),

            const SizedBox(height: 18),

            // 5. Personalization & About
            _buildSectionCard(
              title: 'PERSONALIZATION & ABOUT',
              children: [
                _buildActionTile(
                  icon: Icons.people_outline_rounded,
                  title: 'Favourite Artists',
                  subtitle: 'Tune your recommendations and artist roster',
                  actionLabel: 'Manage',
                  onTap: () => context.push('/favourite-artists'),
                ),
                _buildActionTile(
                  icon: Icons.favorite_outline_rounded,
                  title: 'About Miee',
                  subtitle: 'Miee Desktop Studio',
                  actionLabel: 'Open',
                  onTap: () => context.push('/about-miee'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionCard({
    required String title,
    required List<Widget> children,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: MidnightVelvetTokens.glassPanel(radius: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: MidnightVelvetTokens.fontLabelSmall.copyWith(
              letterSpacing: 1.2,
              color: MidnightVelvetTokens.amberChampagne,
            ),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _buildSwitchTile({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: MidnightVelvetTokens.textDisplay,
                  ),
                ),
                Text(
                  subtitle,
                  style: MidnightVelvetTokens.fontBodyMedium
                      .copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            activeThumbColor: MidnightVelvetTokens.amberChampagne,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required String actionLabel,
    required VoidCallback? onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 19, color: MidnightVelvetTokens.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: MidnightVelvetTokens.textDisplay,
                  ),
                ),
                Text(
                  subtitle,
                  style: MidnightVelvetTokens.fontBodyMedium
                      .copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: onTap,
            child: Text(
              actionLabel,
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: onTap == null
                    ? MidnightVelvetTokens.textMuted
                    : MidnightVelvetTokens.amberChampagne,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
