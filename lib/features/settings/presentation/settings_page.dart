import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/theme_provider.dart';
import '../../../core/storage/hive_service.dart';
import '../../../core/audio/playback_experience_config.dart';
import '../../../core/audio/playback_experience_providers.dart';
import '../../../core/audio/providers.dart';
import '../../library/providers/library_providers.dart';
import '../../media/providers/media_providers.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../auth/providers/auth_providers.dart';
import '../../profile/providers/profile_providers.dart';
import '../../profile/presentation/profile_controller.dart';
import '../../profile/data/profile_image_service.dart';
import '../../../shared/widgets/widgets.dart';
import '../../legal/presentation/legal_document_page.dart';
import '../../about/presentation/miee_dedication_page.dart';
import '../../updates/domain/app_release.dart';
import '../../updates/presentation/widgets/app_update_card.dart';
import '../../updates/providers/app_update_providers.dart';
import '../../sleep_timer/providers/sleep_timer_provider.dart';
import '../../sleep_timer/presentation/sleep_timer_sheet.dart';
import '../../social/providers/social_providers.dart';
import 'settings_controller.dart';

/// Cleaned and unified Settings screen organized strictly into seven categories:
/// 1. Account
/// 2. Personalization
/// 3. Music Library
/// 4. Playback & Notifications
/// 5. Storage & Cache
/// 6. Search History
/// 7. About Miee
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  String _artworkCacheSize = 'Calculating...';
  String _databaseSize = 'Calculating...';
  PermissionStatus _permissionStatus = PermissionStatus.denied;
  bool _isRefreshingMetadata = false;
  bool _isSigningOut = false;

  @override
  void initState() {
    super.initState();
    _loadStats();
    _checkPermission();
  }

  Future<void> _checkPermission() async {
    try {
      final status = await Permission.audio.status;
      if (mounted) {
        setState(() {
          _permissionStatus = status;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadStats() async {
    final cacheBytes = await _calculateCacheSize();
    final dbBytes = await _calculateDatabaseSize();
    if (mounted) {
      setState(() {
        _artworkCacheSize = _formatBytes(cacheBytes);
        _databaseSize = _formatBytes(dbBytes);
      });
    }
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
    int total = 0;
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
    try {
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final file
            in tempDir.list(recursive: false, followLinks: false)) {
          if (file is File &&
              (file.path.endsWith('.png') ||
                  file.path.endsWith('.jpg') ||
                  file.path.endsWith('.img') ||
                  file.path.endsWith('.cache'))) {
            total += await file.length();
          }
        }
      }
    } catch (_) {}
    return total;
  }

  Future<int> _calculateDatabaseSize() async {
    if (kIsWeb) return 0;
    try {
      final docDir = await getApplicationDocumentsDirectory();
      int total = 0;
      if (await docDir.exists()) {
        await for (final file
            in docDir.list(recursive: false, followLinks: false)) {
          if (file is File &&
              (file.path.endsWith('.hive') || file.path.endsWith('.box'))) {
            total += await file.length();
          }
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _clearArtworkCache() async {
    if (kIsWeb) return;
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
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final file
            in tempDir.list(recursive: true, followLinks: false)) {
          if (file is File &&
              (file.path.endsWith('.png') ||
                  file.path.endsWith('.jpg') ||
                  file.path.endsWith('.img'))) {
            try {
              await file.delete();
            } catch (_) {}
          }
        }
      }
      await _loadStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Artwork cache cleared successfully.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to clear artwork cache: $e')),
        );
      }
    }
  }

  Future<void> _clearAppCache() async {
    try {
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final file
            in tempDir.list(recursive: true, followLinks: false)) {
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
          const SnackBar(content: Text('App cache cleared successfully.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to clear app cache: $e')),
        );
      }
    }
  }

  Future<void> _resetLibrary() async {
    try {
      await ref.read(favoritesProvider.notifier).clearAll();
      await ref.read(userPlaylistsProvider.notifier).clearAll();
      await ref.read(searchHistoryProvider.notifier).clearAll();
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final file
            in tempDir.list(recursive: true, followLinks: false)) {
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
              content: Text(
                  'All databases, cache, and preferences have been reset.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to reset library: $e')),
        );
      }
    }
  }

  Future<void> _refreshMetadata() async {
    final isScanning = ref.read(loadingStateProvider);
    if (_isRefreshingMetadata || isScanning) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('A library scan is already in progress.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    setState(() {
      _isRefreshingMetadata = true;
    });

    try {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Refreshing metadata...'),
          duration: Duration(seconds: 2),
        ),
      );

      await ref
          .read(mediaLibraryServiceProvider.notifier)
          .scanDevice(forceRefresh: true);

      if (!mounted) return;

      final mediaState = ref.read(mediaLibraryServiceProvider);
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();

      if (mediaState.errorMessage != null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(mediaState.errorMessage!),
          ),
        );
      } else if (!mediaState.hasPermission) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Storage permission was denied.'),
          ),
        );
      } else {
        final now = DateTime.now();
        final scanStr =
            '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
        await ref
            .read(settingsControllerProvider.notifier)
            .updateLastScanTime(scanStr);
        await _loadStats();

        if (!mounted) return;
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Metadata tags refreshed successfully (${mediaState.songs.length} songs).',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to refresh metadata: $e'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshingMetadata = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsControllerProvider);
    final settingsNotifier = ref.read(settingsControllerProvider.notifier);
    final sleepTimerState = ref.watch(sleepTimerProvider);

    final localSongs = ref.watch(songsProvider);
    final localAlbums = ref.watch(albumsProvider);
    final localArtists = ref.watch(artistsProvider);
    final searchHistoryCount = ref.watch(searchHistoryProvider).length;

    final bottomInset = MediaQuery.of(context).padding.bottom;
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 960;

    final profile = ref.watch(profileProvider);
    final cloudProfile = ref.watch(currentUserProfileProvider);
    final authUser = ref.watch(currentAuthUserProvider);
    final isGuest = ref.watch(guestModeProvider);

    final isGuestSession =
        isGuest || authUser == null || authUser.isAnonymous || profile.isGuest;

    final String resolvedDisplayName;
    final String? resolvedUsername;
    final bool isUserAuthenticated;

    if (isGuestSession) {
      resolvedDisplayName = 'Guest';
      resolvedUsername = null;
      isUserAuthenticated = false;
    } else {
      isUserAuthenticated = true;
      resolvedDisplayName =
          (cloudProfile?.displayName.trim().isNotEmpty == true &&
                  cloudProfile?.displayName != 'Miee Listener' &&
                  cloudProfile?.displayName != 'Miee User')
              ? cloudProfile!.displayName
              : (authUser.displayName != null &&
                      authUser.displayName!.trim().isNotEmpty &&
                      authUser.displayName != 'Miee Listener' &&
                      authUser.displayName != 'Miee User')
                  ? authUser.displayName!
                  : (profile.displayName.isNotEmpty &&
                          profile.displayName != 'Miee User' &&
                          profile.displayName != 'Miee Listener')
                      ? profile.displayName
                      : (authUser.email.isNotEmpty
                          ? authUser.email.split('@').first
                          : 'Miee User');

      resolvedUsername =
          (profile.username != null && profile.username!.isNotEmpty)
              ? profile.username!
              : (resolvedDisplayName != 'Miee User' &&
                      resolvedDisplayName != 'Miee Listener')
                  ? resolvedDisplayName
                      .toLowerCase()
                      .replaceAll(RegExp(r'\s+'), '_')
                  : null;
    }

    final resolvedAvatarUrl = ProfileImageService.pickPreferredAvatarReference(
      isGuest: isGuestSession,
      cloudAvatarUrl: cloudProfile?.avatarUrl,
      localProfilePicturePath: profile.profilePicturePath,
      authPhotoUrl: authUser?.photoUrl,
    );

    final selectedArtists = cloudProfile?.selectedArtists ?? [];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/home');
        }
      },
      child: Scaffold(
        extendBody: true,
        backgroundColor: context.colors.backgroundPrimary,
        appBar: AppHeader(
          title: 'Settings',
          leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded,
                color: context.colors.textPrimary),
            tooltip: 'Back',
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/home');
              }
            },
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isDesktop ? 24.0 : 16.0,
                  vertical: 12.0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── 1. ACCOUNT ──
                    _buildSectionHeader('Account'),
                    _buildSectionCard(
                      children: [
                        _buildAccountProfileTile(
                          context,
                          profile: profile,
                          avatarUrl: resolvedAvatarUrl,
                          displayName: resolvedDisplayName,
                          username: resolvedUsername,
                          email: isUserAuthenticated ? authUser?.email : null,
                          isAuthenticated: isUserAuthenticated,
                        ),
                        if (!isUserAuthenticated) ...[
                          Divider(height: 1),
                          ListTile(
                            leading: Icon(Icons.login_rounded,
                                color: context.colors.textPrimary),
                            title: Text(
                              'Sign In or Register',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: context.colors.textPrimary),
                            ),
                            subtitle: Text(
                              'Sync favorites and playlists across all your devices',
                              style: TextStyle(
                                  color: context.colors.textSecondary),
                            ),
                            trailing: Icon(Icons.chevron_right,
                                color: context.colors.textSecondary),
                            onTap: () => context.push('/login'),
                          ),
                        ] else ...[
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.logout_rounded,
                                color: Colors.redAccent),
                            title: const Text(
                              'Sign Out',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Colors.redAccent),
                            ),
                            subtitle: Text(
                              'Signed in as ${authUser?.email}',
                              style: TextStyle(
                                  color: context.colors.textSecondary),
                            ),
                            onTap: () => _confirmSignOut(context),
                          ),
                        ],
                      ],
                    ),

                    // ── 2. PERSONALIZATION ──
                    _buildSectionHeader('Personalization'),
                    _buildSectionCard(
                      children: [
                        ListTile(
                          leading: Icon(Icons.mic_external_on_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Favourite Artists',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            selectedArtists.isNotEmpty
                                ? '${selectedArtists.length} artists selected for your feed'
                                : (profile.favoriteArtist.isNotEmpty &&
                                        profile.favoriteArtist !=
                                            'Unknown Artist'
                                    ? 'Primary: ${profile.favoriteArtist}'
                                    : 'Select artists to tailor your recommendations'),
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () => context.push('/favourite-artists'),
                        ),
                        if (selectedArtists.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                16.0, 0.0, 16.0, 12.0),
                            child: Wrap(
                              spacing: 8.0,
                              runSpacing: 8.0,
                              children: selectedArtists.map((artist) {
                                return Chip(
                                  label: Text(
                                    artist.name,
                                    style: TextStyle(
                                      fontSize: 12.0,
                                      fontWeight: FontWeight.w500,
                                      color: context.colors.textPrimary,
                                    ),
                                  ),
                                  backgroundColor: context.colors.surfaceInput,
                                  side: BorderSide(
                                      color: context.colors.borderSubtle
                                          .withOpacity(0.8)),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6.0, vertical: 2.0),
                                );
                              }).toList(),
                            ),
                          ),
                        Divider(height: 1),
                        _buildAppearanceTile(context),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.tune_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Preferred Playback Source',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            settings.preferredSource == 'preferLocal'
                                ? 'Prefer Local Audio'
                                : settings.preferredSource == 'preferYouTube'
                                    ? 'Prefer YouTube Music'
                                    : 'Ask Every Time',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          trailing: DropdownButton<String>(
                            value: settings.preferredSource,
                            underline: const SizedBox(),
                            dropdownColor: context.colors.surfaceElevated,
                            style: TextStyle(
                              color: context.colors.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                            icon: Icon(Icons.arrow_drop_down,
                                color: context.colors.textPrimary),
                            items: const [
                              DropdownMenuItem(
                                  value: 'preferLocal',
                                  child: Text('Prefer Local')),
                              DropdownMenuItem(
                                  value: 'preferYouTube',
                                  child: Text('Prefer YouTube')),
                              DropdownMenuItem(
                                  value: 'askEveryTime',
                                  child: Text('Ask Every Time')),
                            ],
                            onChanged: (val) {
                              if (val != null)
                                settingsNotifier.updatePreferredSource(val);
                            },
                          ),
                        ),
                      ],
                    ),

                    // ── 3. MUSIC LIBRARY ──
                    _buildSectionHeader('Music Library'),
                    _buildSectionCard(
                      children: [
                        ListTile(
                          leading: Icon(Icons.sync_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Rescan Music Library',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: settings.lastScanTime != null
                              ? Text('Last scanned: ${settings.lastScanTime}',
                                  style: TextStyle(
                                      color: context.colors.textSecondary))
                              : Text('Scan directories for offline audio files',
                                  style: TextStyle(
                                      color: context.colors.textSecondary)),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () async {
                            if (_isRefreshingMetadata ||
                                ref.read(loadingStateProvider)) return;
                            final messenger = ScaffoldMessenger.of(context);
                            messenger.showSnackBar(
                              const SnackBar(
                                  content: Text('Scanning local library...')),
                            );
                            await ref
                                .read(mediaLibraryServiceProvider.notifier)
                                .scanDevice(forceRefresh: true);
                            final now = DateTime.now();
                            final scanStr =
                                '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
                            await settingsNotifier.updateLastScanTime(scanStr);
                            if (mounted) {
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                      'Library scan completed! Found ${ref.read(songsProvider).length} songs.'),
                                ),
                              );
                            }
                          },
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.refresh_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Refresh Metadata',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Reload tags and local file information',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          trailing: _isRefreshingMetadata
                              ? SizedBox(
                                  width: 18.0,
                                  height: 18.0,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2.0,
                                      color: context.colors.accentTint),
                                )
                              : Icon(Icons.chevron_right,
                                  color: context.colors.textSecondary),
                          onTap:
                              _isRefreshingMetadata ? null : _refreshMetadata,
                        ),
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              vertical: 14.0, horizontal: 16.0),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _buildStatBadge(
                                  'Songs', localSongs.length.toString()),
                              _buildStatBadge(
                                  'Albums', localAlbums.length.toString()),
                              _buildStatBadge(
                                  'Artists', localArtists.length.toString()),
                            ],
                          ),
                        ),
                        if (!kIsWeb &&
                            Platform.isAndroid &&
                            _permissionStatus != PermissionStatus.granted) ...[
                          Divider(height: 1),
                          ListTile(
                            leading: Icon(Icons.folder_shared_outlined,
                                color: context.colors.accentTint),
                            title: const Text('Audio Storage Permission',
                                style: TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: const Text(
                                'Permission is needed to discover songs on your device'),
                            trailing: TextButton(
                              onPressed: () async {
                                final status = await Permission.audio.request();
                                if (mounted)
                                  setState(() => _permissionStatus = status);
                                if (status.isPermanentlyDenied) {
                                  await openAppSettings();
                                }
                              },
                              child: Text('Grant',
                                  style: TextStyle(
                                      color: context.colors.accentTint,
                                      fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ],
                      ],
                    ),

                    // ── 4. PLAYBACK & NOTIFICATIONS ──
                    _buildSectionHeader('Playback & Notifications'),
                    // Batch 5: Audio Quality & Configurable Crossfade
                    // (NO Equalizer, NO Gapless toggle — gapless remains internal.)
                    _buildSectionCard(
                      children: [
                        Consumer(
                          builder: (context, ref, _) {
                            final exp = ref.watch(playbackExperienceProvider);
                            final expNotifier =
                                ref.read(playbackExperienceProvider.notifier);
                            return ListTile(
                              leading: Icon(
                                Icons.high_quality_outlined,
                                color: context.colors.textPrimary,
                              ),
                              title: Text(
                                'Audio Quality',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: context.colors.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                exp.lastActualBitrateKbps != null
                                    ? '${exp.audioQuality.label} • Last stream ${exp.lastActualBitrateKbps} kbps'
                                    : exp.audioQuality.description,
                                style: TextStyle(
                                  color: context.colors.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                              trailing: DropdownButton<AudioQualityPreference>(
                                value: exp.audioQuality,
                                underline: const SizedBox.shrink(),
                                items: AudioQualityPreference.values
                                    .map(
                                      (q) => DropdownMenuItem(
                                        value: q,
                                        child: Text(q.label),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (selected) {
                                  if (selected != null) {
                                    expNotifier.setAudioQuality(selected);
                                  }
                                },
                              ),
                            );
                          },
                        ),
                        Consumer(
                          builder: (context, ref, _) {
                            final exp = ref.watch(playbackExperienceProvider);
                            final expNotifier =
                                ref.read(playbackExperienceProvider.notifier);
                            return ListTile(
                              leading: Icon(
                                Icons.graphic_eq_rounded,
                                color: context.colors.textPrimary,
                              ),
                              title: Text(
                                'Crossfade',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: context.colors.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                exp.crossfadeEnabled
                                    ? '${exp.crossfadeDurationSeconds}s smooth volume transition'
                                    : 'Off (standard track transitions)',
                                style: TextStyle(
                                  color: context.colors.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                              trailing: DropdownButton<int>(
                                value: exp.crossfadeDurationSeconds,
                                underline: const SizedBox.shrink(),
                                items: kCrossfadeDurationOptions
                                    .map(
                                      (sec) => DropdownMenuItem(
                                        value: sec,
                                        child:
                                            Text(sec == 0 ? 'Off' : '${sec}s'),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (selected) {
                                  if (selected != null) {
                                    expNotifier
                                        .setCrossfadeDurationSeconds(selected);
                                    ref
                                        .read(audioHandlerProvider)
                                        .setCrossfadeDurationSeconds(selected);
                                  }
                                },
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    _buildSectionCard(
                      children: [
                        SwitchListTile(
                          secondary: Icon(Icons.play_circle_outline,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Background Playback',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Allow music to continue when app is minimized',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          activeColor: context.colors.accentTint,
                          value: settings.backgroundPlayback,
                          onChanged: (val) =>
                              settingsNotifier.updateBackgroundPlayback(val),
                        ),
                        Divider(height: 1),
                        SwitchListTile(
                          secondary: Icon(Icons.notifications_active_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Media Notification',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Display playback controls in notification drawer',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          activeColor: context.colors.accentTint,
                          value: settings.mediaNotification,
                          onChanged: (val) async {
                            if (val && !kIsWeb && Platform.isAndroid) {
                              final status =
                                  await Permission.notification.status;
                              if (status.isDenied) {
                                final res =
                                    await Permission.notification.request();
                                if (!res.isGranted) return;
                              } else if (status.isPermanentlyDenied) {
                                await openAppSettings();
                                return;
                              }
                            }
                            await settingsNotifier.updateMediaNotification(val);
                          },
                        ),
                        Divider(height: 1),
                        SwitchListTile(
                          secondary: Icon(Icons.screen_lock_portrait_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Lock Screen Controls',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Show playback controls on device lock screen',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          activeColor: context.colors.accentTint,
                          value: settings.lockScreenControls,
                          onChanged: (val) =>
                              settingsNotifier.updateLockScreenControls(val),
                        ),
                        Divider(height: 1),
                        SwitchListTile(
                          secondary: Icon(Icons.restore_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Resume Playback on Startup',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Restore last active song state when Miee starts',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          activeColor: context.colors.accentTint,
                          value: settings.resumePlayback,
                          onChanged: (val) =>
                              settingsNotifier.updateResumePlayback(val),
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.bedtime_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Sleep Timer',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            sleepTimerState.statusDescription,
                            style: TextStyle(
                              color: sleepTimerState.isActive
                                  ? context.colors.accentTint
                                  : context.colors.textSecondary,
                              fontWeight: sleepTimerState.isActive
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (sleepTimerState.isActive)
                                Container(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: context.colors.accentTint
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    sleepTimerState.isCountdown
                                        ? sleepTimerState.formattedRemainingTime
                                        : '1 Song',
                                    style: TextStyle(
                                      color: context.colors.accentTint,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              const SizedBox(width: 4),
                              Icon(Icons.chevron_right,
                                  color: context.colors.textSecondary),
                            ],
                          ),
                          onTap: () => SleepTimerSheet.show(context),
                        ),
                      ],
                    ),

                    // ── 5. STORAGE & CACHE ──
                    _buildSectionHeader('Storage & Cache'),
                    _buildSectionCard(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              vertical: 14.0, horizontal: 16.0),
                          child: Column(
                            children: [
                              _buildStorageRow(
                                  'Artwork Cache Size', _artworkCacheSize),
                              const SizedBox(height: 8.0),
                              _buildStorageRow(
                                  'Playlist Database Size', _databaseSize),
                            ],
                          ),
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.image_not_supported_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Clear Artwork Cache',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Free up image storage ($_artworkCacheSize)',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          onTap: () => _confirmAction(
                            context,
                            title: 'Clear Artwork Cache?',
                            message:
                                'Locally cached album covers will be deleted. They will automatically re-download when needed.',
                            actionLabel: 'Clear Cache',
                            onConfirm: _clearArtworkCache,
                          ),
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.cleaning_services_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Clear App Cache',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Delete temporary application cache files',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          onTap: () => _confirmAction(
                            context,
                            title: 'Clear App Cache?',
                            message:
                                'This clears temporary media files and scratch storage.',
                            actionLabel: 'Clear Cache',
                            onConfirm: _clearAppCache,
                          ),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.delete_forever_outlined,
                              color: Colors.redAccent),
                          title: const Text(
                            'Reset Library & Data',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: Colors.redAccent),
                          ),
                          subtitle: Text(
                            'Wipe all custom playlists, favorites, and history',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          onTap: () => _confirmAction(
                            context,
                            title: 'Reset Library?',
                            message:
                                'Are you sure you want to delete all custom playlists, favorites, search history, and stored preferences? This is a destructive action that cannot be undone.',
                            actionLabel: 'Wipe Everything',
                            isDestructive: true,
                            onConfirm: _resetLibrary,
                          ),
                        ),
                      ],
                    ),

                    // ── 6. SEARCH HISTORY ──
                    _buildSectionHeader('Search History'),
                    _buildSectionCard(
                      children: [
                        ListTile(
                          leading: Icon(Icons.manage_search_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Search History',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            '$searchHistoryCount cached queries in local search history',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.delete_sweep_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Clear Search History',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Remove all recent search queries and suggestions',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          onTap: () => _confirmAction(
                            context,
                            title: 'Clear Search History?',
                            message:
                                'All your cached and recent search queries will be removed.',
                            actionLabel: 'Clear',
                            onConfirm: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              await ref
                                  .read(searchHistoryProvider.notifier)
                                  .clearAll();
                              if (mounted) {
                                messenger.showSnackBar(
                                  const SnackBar(
                                      content: Text('Search history cleared.')),
                                );
                              }
                            },
                          ),
                        ),
                      ],
                    ),

                    // ── PRIVACY & SOCIAL ──
                    _buildSectionHeader('Privacy & Social'),
                    _buildSectionCard(
                      children: [
                        Consumer(
                          builder: (context, ref, _) {
                            final shareActivity =
                                ref.watch(shareListeningActivityProvider);
                            final authUser = ref.watch(currentAuthUserProvider);
                            return SwitchListTile(
                              secondary: Icon(
                                Icons.visibility_outlined,
                                color: context.colors.textPrimary,
                              ),
                              title: Text(
                                'Share listening activity',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: context.colors.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                "Allow your friends to see what you're playing and your recently played songs.",
                                style: TextStyle(
                                  color: context.colors.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                              value: shareActivity,
                              activeThumbColor: context.colors.accentCobalt,
                              onChanged: authUser == null
                                  ? null
                                  : (val) async {
                                      try {
                                        await ref
                                            .read(shareListeningActivityProvider
                                                .notifier)
                                            .setEnabled(val);
                                      } catch (e) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.maybeOf(context)
                                              ?.showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Could not update privacy setting: $e',
                                              ),
                                            ),
                                          );
                                        }
                                      }
                                    },
                            );
                          },
                        ),
                        Consumer(
                          builder: (context, ref, _) {
                            final authUser = ref.watch(currentAuthUserProvider);
                            if (authUser == null) {
                              return const SizedBox.shrink();
                            }
                            return ListTile(
                              leading: const Icon(
                                Icons.person_remove_outlined,
                                color: Colors.redAccent,
                              ),
                              title: const Text(
                                'Delete account',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Colors.redAccent,
                                ),
                              ),
                              subtitle: Text(
                                'Permanently delete your account and personal data',
                                style: TextStyle(
                                  color: context.colors.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                              onTap: () =>
                                  _showDeleteAccountDialog(authUser.email),
                            );
                          },
                        ),
                      ],
                    ),

                    // ── 7. ABOUT MIEE ──
                    _buildSectionHeader('About Miee'),
                    _buildSectionCard(
                      children: [
                        ListTile(
                          leading: Icon(Icons.bookmark_outline_rounded,
                              color: context.colors.textPrimary),
                          title: Text(
                            'About Miee',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'A quiet note on how this space came to be',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () =>
                              Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const MieeDedicationPage(),
                            ),
                          ),
                        ),
                        Divider(height: 1),
                        Consumer(
                          builder: (context, ref, _) {
                            final updateState = ref.watch(appUpdateProvider);
                            final installed = updateState.installedVersion;
                            final versionText = installed != null
                                ? 'v${installed.versionName} (Build ${installed.versionCode})'
                                : 'v3.0.0 (Build 3)';
                            final statusText = updateState.status ==
                                    UpdateStatus.checking
                                ? 'Checking for updates…'
                                : updateState.hasUpdate
                                    ? 'Update available: v${updateState.latestRelease!.versionName}'
                                    : 'Up to date • Tap to check';
                            return ListTile(
                              leading: Icon(Icons.system_update_rounded,
                                  color: updateState.hasUpdate
                                      ? context.colors.accentTint
                                      : context.colors.textPrimary),
                              title: Text(
                                'App Updates',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: context.colors.textPrimary),
                              ),
                              subtitle: Text(
                                '$versionText • $statusText',
                                style: TextStyle(
                                  color: updateState.hasUpdate
                                      ? context.colors.accentTint
                                      : context.colors.textSecondary,
                                ),
                              ),
                              trailing: Icon(Icons.chevron_right,
                                  color: context.colors.textSecondary),
                              onTap: () async {
                                await ref
                                    .read(appUpdateProvider.notifier)
                                    .checkForUpdates(force: true);
                                if (!context.mounted) return;
                                final latest = ref.read(appUpdateProvider);
                                if (latest.hasUpdate) {
                                  await showModalBottomSheet<void>(
                                    context: context,
                                    backgroundColor: Colors.transparent,
                                    isScrollControlled: true,
                                    builder: (sheetCtx) => SafeArea(
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Consumer(
                                          builder: (_, sheetRef, __) {
                                            final s = sheetRef
                                                .watch(appUpdateProvider);
                                            final n = sheetRef.read(
                                                appUpdateProvider.notifier);
                                            final r = s.latestRelease;
                                            if (r == null) {
                                              return const SizedBox.shrink();
                                            }
                                            return Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                AppUpdateCard(),
                                                if (s
                                                    .isDismissedForCurrentRelease)
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.all(
                                                            20),
                                                    decoration: BoxDecoration(
                                                      color: sheetCtx
                                                          .colors.surfaceCard,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              20),
                                                    ),
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          'Miee ${r.versionName} available',
                                                          style: TextStyle(
                                                            fontSize: 16,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: sheetCtx
                                                                .colors
                                                                .textPrimary,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                            height: 8),
                                                        Text(
                                                          'You previously ignored this release.',
                                                          style: TextStyle(
                                                            color: sheetCtx
                                                                .colors
                                                                .textSecondary,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                            height: 16),
                                                        ElevatedButton(
                                                          onPressed: () {
                                                            n.downloadAndInstallUpdate();
                                                            Navigator.of(
                                                                    sheetCtx)
                                                                .pop();
                                                          },
                                                          child: const Text(
                                                              'Update now'),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                  );
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        latest.errorMessage ??
                                            'Miee is up to date ($versionText).',
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                            );
                          },
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.info_outline,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Miee Version',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                              'v3.0.0 (Build 3) • Production Release',
                              style: TextStyle(
                                  color: context.colors.textSecondary)),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () =>
                              Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const LegalDocumentPage(
                                  initialTab: LegalTab.about),
                            ),
                          ),
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.library_books_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Open Source Licenses',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                            'Review third-party library notices and license terms',
                            style:
                                TextStyle(color: context.colors.textSecondary),
                          ),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () =>
                              Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const LegalDocumentPage(
                                  initialTab: LegalTab.licenses),
                            ),
                          ),
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.privacy_tip_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Privacy Policy',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                              'Review data handling, cloud sync, and user rights',
                              style: TextStyle(
                                  color: context.colors.textSecondary)),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () =>
                              Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const LegalDocumentPage(
                                  initialTab: LegalTab.privacyPolicy),
                            ),
                          ),
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.gavel_outlined,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Terms of Service',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text(
                              'Review conditions of usage, content rights, and disclaimers',
                              style: TextStyle(
                                  color: context.colors.textSecondary)),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () =>
                              Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const LegalDocumentPage(
                                  initialTab: LegalTab.termsOfService),
                            ),
                          ),
                        ),
                        Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.mail_outline_rounded,
                              color: context.colors.textPrimary),
                          title: Text(
                            'Contact Support',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary),
                          ),
                          subtitle: Text('imposterz.rev02@gmail.com',
                              style: TextStyle(
                                  color: context.colors.textSecondary)),
                          trailing: Icon(Icons.open_in_new_rounded,
                              size: 18.0, color: context.colors.textSecondary),
                          onTap: () => _contactSupport(context),
                        ),
                      ],
                    ),

                    // Bottom padding allowing clean scroll above bottom navigation bar
                    SizedBox(height: 96.0 + bottomInset),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── REUSABLE UI BUILDERS ───────────────────────────────────────────────────

  Widget _buildSectionHeader(String title) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 24.0, bottom: 8.0, left: 4.0),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 16.0,
          fontWeight: FontWeight.w700,
          color: c.textPrimary,
          letterSpacing: 0.1,
        ),
      ),
    );
  }

  Widget _buildAppearanceTile(BuildContext context) {
    final currentMode = ref.watch(themeModeProvider);
    final c = context.colors;

    const options = <(ThemeMode, String, IconData)>[
      (ThemeMode.system, 'System', Icons.brightness_auto_outlined),
      (ThemeMode.light, 'Light', Icons.light_mode_outlined),
      (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
    ];

    final subtitleText = switch (currentMode) {
      ThemeMode.light => 'Always use Miee Light Mode',
      ThemeMode.dark => 'Always use Midnight Obsidian Dark Mode',
      ThemeMode.system => 'Follow Android system appearance',
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 14.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.palette_outlined, color: c.textPrimary),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Appearance',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15.5,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitleText,
                      style: TextStyle(
                        fontSize: 13.0,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: c.surfaceInput,
              borderRadius: BorderRadius.circular(12.0),
              border: Border.all(color: c.borderSubtle, width: 1.0),
            ),
            padding: const EdgeInsets.all(4.0),
            child: Row(
              children: options.map((opt) {
                final (mode, label, icon) = opt;
                final isSelected = currentMode == mode;
                return Expanded(
                  child: Semantics(
                    button: true,
                    selected: isSelected,
                    label: 'Appearance: $label',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9.0),
                      onTap: () => ref
                          .read(themeModeProvider.notifier)
                          .setThemeMode(mode),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                            vertical: 9.0, horizontal: 6.0),
                        decoration: BoxDecoration(
                          color:
                              isSelected ? c.accentCobalt : Colors.transparent,
                          borderRadius: BorderRadius.circular(9.0),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              icon,
                              size: 16.0,
                              color: isSelected ? c.onPrimary : c.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: isSelected
                                      ? c.onPrimary
                                      : c.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard({required List<Widget> children}) {
    final c = context.colors;
    return Material(
      color: c.surfaceCard,
      borderRadius: BorderRadius.circular(16.0),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16.0),
          border: Border.all(
              color: c.borderSubtle.withValues(alpha: 0.7), width: 1.0),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  Widget _buildAccountProfileTile(
    BuildContext context, {
    required dynamic profile,
    String? avatarUrl,
    required String displayName,
    String? username,
    String? email,
    required bool isAuthenticated,
  }) {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => _showAvatarOptions(context),
            child: Stack(
              alignment: Alignment.bottomRight,
              children: [
                ProfileAvatar(
                  imageUrl:
                      avatarUrl ?? (profile.profilePicturePath as String?),
                  size: 60.0,
                ),
                Container(
                  width: 20.0,
                  height: 20.0,
                  decoration: BoxDecoration(
                    color: context.colors.accentTint,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.camera_alt,
                      size: 11.0, color: Colors.white),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14.0),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        displayName,
                        style: TextStyle(
                          fontSize: 16.0,
                          fontWeight: FontWeight.bold,
                          color: context.colors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8.0),
                    Container(
                      padding:
                          EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
                      decoration: BoxDecoration(
                        color: isAuthenticated
                            ? context.colors.accentTint.withOpacity(0.12)
                            : context.colors.textSecondary.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(6.0),
                      ),
                      child: Text(
                        isAuthenticated ? 'Signed In' : 'Guest',
                        style: TextStyle(
                          fontSize: 11.0,
                          fontWeight: FontWeight.w600,
                          color: isAuthenticated
                              ? context.colors.accentTint
                              : context.colors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (username != null && username.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: 2.0),
                    child: Text(
                      '@$username',
                      style: TextStyle(
                          fontSize: 13.0, color: context.colors.textSecondary),
                    ),
                  )
                else if (email != null && email.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: 2.0),
                    child: Text(
                      email,
                      style: TextStyle(
                          fontSize: 13.0, color: context.colors.textSecondary),
                    ),
                  ),
                const SizedBox(height: 8.0),
                SizedBox(
                  height: 30.0,
                  child: OutlinedButton(
                    onPressed: () => context.push('/profile'),
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.symmetric(horizontal: 12.0),
                      side: BorderSide(color: context.colors.borderSubtle),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8.0),
                      ),
                    ),
                    child: Text(
                      'Manage Profile',
                      style: TextStyle(
                          fontSize: 12.0,
                          color: context.colors.textPrimary,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showAvatarOptions(BuildContext context) {
    final profile = ref.read(profileProvider);
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: context.colors.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24.0)),
      ),
      builder: (bottomSheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: EdgeInsets.symmetric(vertical: 8.0),
                decoration: BoxDecoration(
                  color: context.colors.borderSubtle,
                  borderRadius: BorderRadius.circular(2.0),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12.0),
                child: Text(
                  'Profile Photo',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 18.0,
                      color: context.colors.textPrimary),
                ),
              ),
              Divider(color: context.colors.borderSubtle, height: 1),
              ListTile(
                leading: Icon(Icons.photo_camera_outlined,
                    color: context.colors.textPrimary),
                title: Text('Take Photo',
                    style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: context.colors.textPrimary)),
                onTap: () {
                  Navigator.pop(bottomSheetCtx);
                  _pickSettingsProfileImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Icon(Icons.photo_library_outlined,
                    color: context.colors.textPrimary),
                title: Text('Choose from Gallery',
                    style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: context.colors.textPrimary)),
                onTap: () {
                  Navigator.pop(bottomSheetCtx);
                  _pickSettingsProfileImage(ImageSource.gallery);
                },
              ),
              if (profile.profilePicturePath != null &&
                  profile.profilePicturePath!.isNotEmpty)
                ListTile(
                  leading:
                      const Icon(Icons.delete_outline, color: Colors.redAccent),
                  title: const Text('Remove Photo',
                      style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: Colors.redAccent)),
                  onTap: () {
                    Navigator.pop(bottomSheetCtx);
                    _removeSettingsProfileImage();
                  },
                ),
              const SizedBox(height: 16.0),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickSettingsProfileImage(ImageSource source) async {
    final result = await ProfileImageService.selectAndCropProfilePicture(
      context: context,
      ref: ref,
      source: source,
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
  }

  Future<void> _removeSettingsProfileImage() async {
    await ProfileImageService.removeProfilePicture(ref);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile photo removed.')),
      );
    }
  }

  Widget _buildStatBadge(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 20.0,
            fontWeight: FontWeight.bold,
            color: context.colors.textPrimary,
          ),
        ),
        const SizedBox(height: 2.0),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.0,
            fontWeight: FontWeight.w500,
            color: context.colors.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildStorageRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14.0,
              color: context.colors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8.0),
        Text(
          value,
          style: TextStyle(
            fontSize: 14.0,
            fontWeight: FontWeight.w600,
            color: context.colors.textPrimary,
          ),
        ),
      ],
    );
  }

  void _confirmAction(
    BuildContext context, {
    required String title,
    required String message,
    required String actionLabel,
    required VoidCallback onConfirm,
    bool isDestructive = false,
  }) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: context.colors.surfaceCard,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
        title: Text(title,
            style: TextStyle(
                fontWeight: FontWeight.bold,
                color: context.colors.textPrimary)),
        content: Text(message,
            style: TextStyle(color: context.colors.textSecondary)),
        actions: [
          TextButton(
            child: Text('Cancel',
                style: TextStyle(color: context.colors.textSecondary)),
            onPressed: () => Navigator.pop(dialogCtx),
          ),
          TextButton(
            child: Text(
              actionLabel,
              style: TextStyle(
                color: isDestructive
                    ? Colors.redAccent
                    : context.colors.accentTint,
                fontWeight: FontWeight.bold,
              ),
            ),
            onPressed: () {
              Navigator.pop(dialogCtx);
              onConfirm();
            },
          ),
        ],
      ),
    );
  }

  void _showDeleteAccountDialog(String userEmail) {
    final passwordController = TextEditingController();
    final confirmController = TextEditingController();
    bool isDeleting = false;
    bool obscurePassword = true;
    String? errorMessage;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: context.colors.surfaceCard,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
          title: Text(
            'Delete Account',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: context.colors.textPrimary,
            ),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'This action is permanent and cannot be undone. Your account, liked songs, playlists you own, and listening history will be deleted. Shared rooms and playlists owned by others will remain intact.',
                    style: TextStyle(
                      color: context.colors.textSecondary,
                      fontSize: 13.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: passwordController,
                    obscureText: obscurePassword,
                    enabled: !isDeleting,
                    decoration: InputDecoration(
                      labelText: 'Confirm password',
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setDialogState(
                          () => obscurePassword = !obscurePassword,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: confirmController,
                    enabled: !isDeleting,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Type DELETE to confirm',
                    ),
                  ),
                  if (errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      errorMessage!,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isDeleting
                  ? null
                  : () {
                      passwordController.dispose();
                      confirmController.dispose();
                      Navigator.pop(dialogCtx);
                    },
              child: Text(
                'Cancel',
                style: TextStyle(color: context.colors.textSecondary),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              onPressed: isDeleting
                  ? null
                  : () async {
                      final password = passwordController.text;
                      final confirmation = confirmController.text.trim();
                      if (password.isEmpty) {
                        setDialogState(() {
                          errorMessage =
                              'Please enter your password to verify your identity.';
                        });
                        return;
                      }
                      if (confirmation != 'DELETE') {
                        setDialogState(() {
                          errorMessage =
                              'Please type DELETE exactly to confirm permanent deletion.';
                        });
                        return;
                      }

                      final messenger = ScaffoldMessenger.of(context);
                      final router = GoRouter.of(context);
                      setDialogState(() {
                        isDeleting = true;
                        errorMessage = null;
                      });

                      try {
                        final authRepo = ref.read(authRepositoryProvider);
                        await authRepo.reauthenticateWithPassword(
                          email: userEmail,
                          password: password,
                        );
                        await authRepo.deleteAccount();

                        // Clean up local account-specific data & auth state only
                        // AFTER privileged server deletion succeeds.
                        await HiveService.clearUserDataBoxes();
                        ref
                            .read(passwordRecoveryProvider.notifier)
                            .clearRecoveryState();
                        ref
                            .read(emailVerificationProvider.notifier)
                            .clearVerificationState();
                        try {
                          await ref
                              .read(authControllerProvider.notifier)
                              .signOut();
                        } catch (_) {}

                        passwordController.dispose();
                        confirmController.dispose();
                        if (dialogCtx.mounted) {
                          Navigator.pop(dialogCtx);
                        }
                        if (mounted) {
                          router.go('/login');
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Your account has been permanently deleted.',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        if (dialogCtx.mounted) {
                          setDialogState(() {
                            isDeleting = false;
                            errorMessage =
                                e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      }
                    },
              child: isDeleting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Delete Forever'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmSignOut(BuildContext context) {
    if (_isSigningOut) return;

    showDialog<void>(
      context: context,
      barrierDismissible: !_isSigningOut,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: context.colors.surfaceCard,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
          title: Text('Sign Out',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: context.colors.textPrimary)),
          content: _isSigningOut
              ? Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: context.colors.accentTint),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        'Signing out of Miee...',
                        style: TextStyle(color: context.colors.textSecondary),
                      ),
                    ),
                  ],
                )
              : Text(
                  'Are you sure you want to sign out of your Miee account? Local offline songs will remain accessible.',
                  style: TextStyle(color: context.colors.textSecondary),
                ),
          actions: _isSigningOut
              ? null
              : [
                  TextButton(
                    child: Text('Cancel',
                        style: TextStyle(color: context.colors.textSecondary)),
                    onPressed: () => Navigator.pop(dialogCtx),
                  ),
                  TextButton(
                    child: const Text('Sign Out',
                        style: TextStyle(
                            color: Colors.redAccent,
                            fontWeight: FontWeight.bold)),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final router = GoRouter.of(context);
                      setDialogState(() {
                        _isSigningOut = true;
                      });
                      try {
                        await ref
                            .read(authControllerProvider.notifier)
                            .signOut();
                        if (mounted && dialogCtx.mounted) {
                          Navigator.pop(dialogCtx);
                        }
                        if (mounted) {
                          router.go('/login');
                          messenger.showSnackBar(
                            const SnackBar(
                                content: Text('Signed out successfully.')),
                          );
                        }
                      } catch (e) {
                        if (mounted && dialogCtx.mounted) {
                          setDialogState(() {
                            _isSigningOut = false;
                          });
                        }
                        if (mounted) {
                          setState(() {
                            _isSigningOut = false;
                          });
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Sign out failed: ${e.toString().replaceFirst('Exception: ', '')}'),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      } finally {
                        if (mounted) {
                          setState(() {
                            _isSigningOut = false;
                          });
                        }
                      }
                    },
                  ),
                ],
        ),
      ),
    );
  }

  void _showInfoDialog(String title, String body) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.colors.surfaceCard,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
        title: Text(title,
            style: TextStyle(
                fontWeight: FontWeight.bold,
                color: context.colors.textPrimary)),
        content: Text(body,
            style: TextStyle(color: context.colors.textSecondary, height: 1.4)),
        actions: [
          TextButton(
            child: Text('OK',
                style: TextStyle(
                    color: context.colors.accentTint,
                    fontWeight: FontWeight.bold)),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Future<void> _contactSupport(BuildContext context) async {
    final Uri emailUri = Uri(
      scheme: 'mailto',
      path: 'imposterz.rev02@gmail.com',
      queryParameters: {
        'subject': 'Miee Support & Feedback (v3.0.0)',
      },
    );
    try {
      if (await canLaunchUrl(emailUri)) {
        await launchUrl(emailUri, mode: LaunchMode.externalApplication);
      } else {
        if (context.mounted) {
          _showInfoDialog(
            'Contact Support',
            'Please send your inquiries, bug reports, or feedback directly to our official support email:\n\nimposterz.rev02@gmail.com',
          );
        }
      }
    } catch (_) {
      if (context.mounted) {
        _showInfoDialog(
          'Contact Support',
          'Please send your inquiries, bug reports, or feedback directly to our official support email:\n\nimposterz.rev02@gmail.com',
        );
      }
    }
  }
}
