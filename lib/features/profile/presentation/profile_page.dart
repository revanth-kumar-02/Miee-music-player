import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../shared/widgets/widgets.dart';
import '../../library/providers/library_providers.dart';
import '../../../../core/storage/adapters/history_entry.dart';
import '../../../../core/sync/sync_state.dart';
import '../../../../core/sync/sync_manager.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../auth/providers/auth_providers.dart';
import '../domain/profile_model.dart';
import '../providers/profile_providers.dart';
import 'profile_controller.dart';
import '../data/profile_image_service.dart';

/// User Profile screen detailing stats, custom details, preferences, and offline-first cloud sync actions.
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final profile = ref.watch(profileProvider);
    final profileNotifier = ref.read(profileProvider.notifier);
    final cloudProfile = ref.watch(currentUserProfileProvider);
    final authUser = ref.watch(currentAuthUserProvider);
    final isGuest = ref.watch(guestModeProvider);

    final isGuestSession = isGuest || authUser == null || authUser.isAnonymous || profile.isGuest;

    final String resolvedDisplayName;
    final String? resolvedUsername;

    if (isGuestSession) {
      resolvedDisplayName = 'Guest';
      resolvedUsername = null;
    } else {
      resolvedDisplayName = (cloudProfile?.displayName.trim().isNotEmpty == true &&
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

      resolvedUsername = (profile.username != null && profile.username!.isNotEmpty)
          ? profile.username!
          : (resolvedDisplayName != 'Miee User' && resolvedDisplayName != 'Miee Listener')
              ? resolvedDisplayName.toLowerCase().replaceAll(RegExp(r'\s+'), '_')
              : null;
    }

    final resolvedAvatarUrl = (profile.profilePicturePath != null && profile.profilePicturePath!.isNotEmpty)
        ? profile.profilePicturePath
        : (!isGuestSession && cloudProfile?.avatarUrl?.isNotEmpty == true
            ? cloudProfile!.avatarUrl
            : (!isGuestSession ? authUser.photoUrl : null));

    // Watch auth and sync states
    final authState = ref.watch(authControllerProvider);
    final authNotifier = ref.read(authControllerProvider.notifier);
    final syncState = ref.watch(syncStateProvider);
    final syncManager = ref.read(syncManagerProvider);

    // Watch dynamic data for listening statistics calculation
    final playlists = ref.watch(userPlaylistsProvider);
    final favorites = ref.watch(favoritesProvider);
    final recentlyPlayedAsync = ref.watch(recentlyPlayedProvider);
    final recentlyPlayedList = recentlyPlayedAsync.value ?? [];

    // Calculate Dynamic Statistics
    final totalSongsPlayed = recentlyPlayedList.length;
    
    // Total listening time: Sum duration of recently played items
    int totalListeningSecs = recentlyPlayedList.fold(0, (sum, entry) => sum + _parseDurationToSeconds(entry.track.duration));
    final totalListeningMins = (totalListeningSecs / 60).toStringAsFixed(1);

    // Calculate dynamic favorite artist based on history count
    final favoriteArtistCalculated = _calculateFavoriteArtist(recentlyPlayedList);

    // Member since date formatting
    final memberSince = _formatDate(profile.createdDate);

    final bottomInset = MediaQuery.of(context).padding.bottom;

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
        appBar: AppHeader(
          title: 'Profile',
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/home');
              }
            },
            splashRadius: 20.0,
          ),
        ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: SingleChildScrollView(
                padding: const EdgeInsets.all(16.0),
                child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 12.0),
              
              // Profile Picture & Name Display
              Stack(
                alignment: Alignment.bottomRight,
                children: [
                  ProfileAvatar(
                    imageUrl: resolvedAvatarUrl,
                    size: 96.0,
                  ),
                  CircleAvatar(
                    backgroundColor: theme.colorScheme.primary,
                    radius: 18.0,
                    child: IconButton(
                      icon: const Icon(Icons.camera_alt, size: 16.0, color: Colors.white),
                      onPressed: () => _showEditProfilePictureSheet(context, ref, profileNotifier),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16.0),

              Text(
                resolvedDisplayName,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (resolvedUsername != null && resolvedUsername.isNotEmpty)
                Text(
                  '@$resolvedUsername',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: 6.0),
              Text(
                'Member Since $memberSince',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),

              const SizedBox(height: 24.0),

              // ── Cloud Integration Section ──
              _buildSectionTitle(context, 'Cloud Integration'),
              Card(
                elevation: 0,
                color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (authState.user != null) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Linked Cloud Account',
                                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    authState.user!.email ?? 'Anonymous User',
                                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.logout, color: Colors.red),
                              onPressed: () => _showSignOutDialog(context, authNotifier, syncManager),
                            ),
                          ],
                        ),
                        const Divider(height: 24.0),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Sync Status',
                                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                                ),
                                _buildSyncStatusText(context, syncState),
                              ],
                            ),
                            ElevatedButton.icon(
                              icon: const Icon(Icons.sync, size: 16),
                              label: const Text('Sync Now'),
                              onPressed: syncState.status == SyncStatus.syncing ? null : () => syncManager.triggerSync(force: true),
                            ),
                          ],
                        ),
                      ] else ...[
                        Text(
                          'Back up to the Cloud',
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4.0),
                        Text(
                          'Synchronize your playlists, favorites, history, and preferences across your devices securely.',
                          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 12.0),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.cloud_queue),
                            label: const Text('Connect to Cloud'),
                            onPressed: () => _showAuthDialog(context, ref, authNotifier, syncManager),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16.0),

              // Listening Statistics Row Grid
              _buildSectionTitle(context, 'Listening Statistics'),
              Card(
                elevation: 0,
                color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildStatItem(context, 'Songs Played', totalSongsPlayed.toString()),
                          _buildStatItem(context, 'Listening Time', '$totalListeningMins m'),
                          _buildStatItem(context, 'Playlists', playlists.length.toString()),
                        ],
                      ),
                      const Divider(height: 24.0),
                      _buildStorageRow(context, 'Top Artist (History)', favoriteArtistCalculated),
                      const SizedBox(height: 8.0),
                      _buildStorageRow(context, 'Favorite Genre (Profile)', profile.favoriteGenre),
                      const SizedBox(height: 8.0),
                      _buildStorageRow(context, 'Favorite Artist (Profile)', profile.favoriteArtist),
                      const SizedBox(height: 8.0),
                      _buildStorageRow(context, 'Favorites Count', '${favorites.length} tracks'),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16.0),

              // Quick Actions Panel
              _buildSectionTitle(context, 'Quick Actions'),
              Card(
                elevation: 0,
                color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.edit_outlined),
                      title: const Text('Edit Profile'),
                      subtitle: const Text('Modify name, username, genres, and photo'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _showEditProfileDialog(context, ref, profile, profileNotifier),
                    ),
                    ListTile(
                      leading: const Icon(Icons.settings_outlined),
                      title: const Text('Application Settings'),
                      subtitle: const Text('Playback rules, storage cache, notifications'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/settings'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.info_outline),
                      title: const Text('About Miee'),
                      subtitle: const Text('App information and software details'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        showDialog(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('About Miee'),
                            content: const Text('Miee is an offline-first, premium minimalist audio playback player. Fully written in Flutter using Clean Architecture principles, Hive storage persistence, and Riverpod providers.\n\nBuilt by the Antigravity Team.'),
                            actions: [
                              TextButton(
                                child: const Text('OK'),
                                onPressed: () => Navigator.pop(context),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              SizedBox(height: 100.0 + bottomInset),
            ],
          ),
        ),
      ),
    ),
  );
}

  Widget _buildSectionTitle(BuildContext context, String title) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: 4.0, bottom: 8.0, top: 12.0),
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.bold,
              ),
        ),
      ),
    );
  }

  Widget _buildStatItem(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(
          value,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 4.0),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildStorageRow(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Widget _buildSyncStatusText(BuildContext context, SyncState state) {
    final theme = Theme.of(context);
    switch (state.status) {
      case SyncStatus.idle:
        return Text(
          'Up to date',
          style: theme.textTheme.bodySmall?.copyWith(color: Colors.green),
        );
      case SyncStatus.syncing:
        return Text(
          'Syncing in background...',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary),
        );
      case SyncStatus.success:
        final timeStr = state.lastSynced != null
            ? '${state.lastSynced!.hour.toString().padLeft(2, '0')}:${state.lastSynced!.minute.toString().padLeft(2, '0')}'
            : '';
        return Text(
          'Last synced at $timeStr',
          style: theme.textTheme.bodySmall?.copyWith(color: Colors.green),
        );
      case SyncStatus.error:
        final shortMsg = state.message != null && state.message!.isNotEmpty
            ? state.message!.replaceFirst('Exception: ', '').split('\n').first
            : 'Retrying...';
        return GestureDetector(
          onTap: () {
            if (state.message != null && state.message!.isNotEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Sync Error: ${state.message}'),
                  backgroundColor: Colors.redAccent,
                  duration: const Duration(seconds: 5),
                ),
              );
            }
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  'Sync failed ($shortMsg)',
                  style: theme.textTheme.bodySmall?.copyWith(color: Colors.red, fontWeight: FontWeight.w500),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.info_outline, size: 12, color: Colors.red),
            ],
          ),
        );
    }
  }

  String _calculateFavoriteArtist(List<HistoryEntry> history) {
    if (history.isEmpty) return 'None';
    final counts = <String, int>{};
    for (final entry in history) {
      final artist = entry.track.artist;
      counts[artist] = (counts[artist] ?? 0) + 1;
    }
    var fav = 'None';
    var maxVal = 0;
    counts.forEach((k, v) {
      if (v > maxVal) {
        maxVal = v;
        fav = k;
      }
    });
    return fav;
  }

  String _formatDate(DateTime date) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    return "${months[date.month - 1]} ${date.year}";
  }

  void _showEditProfilePictureSheet(BuildContext context, WidgetRef ref, ProfileController notifier) {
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
                padding: EdgeInsets.symmetric(vertical: 12.0),
                child: Text(
                  'Profile Photo',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18.0, color: context.colors.textPrimary),
                ),
              ),
              Divider(color: context.colors.borderSubtle, height: 1),
              ListTile(
                leading: Icon(Icons.photo_camera_outlined, color: context.colors.textPrimary),
                title: Text('Take Photo', style: TextStyle(fontWeight: FontWeight.w500, color: context.colors.textPrimary)),
                onTap: () {
                  Navigator.pop(bottomSheetCtx);
                  _pickProfileImage(context, ref, ImageSource.camera);
                },
              ),
              ListTile(
                leading: Icon(Icons.photo_library_outlined, color: context.colors.textPrimary),
                title: Text('Choose from Gallery', style: TextStyle(fontWeight: FontWeight.w500, color: context.colors.textPrimary)),
                onTap: () {
                  Navigator.pop(bottomSheetCtx);
                  _pickProfileImage(context, ref, ImageSource.gallery);
                },
              ),
              if (profile.profilePicturePath != null && profile.profilePicturePath!.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  title: const Text('Remove Photo', style: TextStyle(fontWeight: FontWeight.w500, color: Colors.redAccent)),
                  onTap: () async {
                    Navigator.pop(bottomSheetCtx);
                    await ProfileImageService.removeProfilePicture(ref);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Profile photo removed.')),
                      );
                    }
                  },
                ),
              const SizedBox(height: 16.0),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickProfileImage(
    BuildContext context,
    WidgetRef ref,
    ImageSource source,
  ) async {
    final result = await ProfileImageService.selectAndCropProfilePicture(
      context: context,
      ref: ref,
      source: source,
    );

    if (!context.mounted) return;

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

  void _showEditProfileDialog(
    BuildContext context,
    WidgetRef ref,
    ProfileModel profile,
    ProfileController notifier,
  ) {
    final nameController = TextEditingController(text: profile.displayName);
    final userController = TextEditingController(text: profile.username ?? '');
    final genreController = TextEditingController(
      text: profile.favoriteGenre == 'Unknown' ? '' : profile.favoriteGenre,
    );
    final artistController = TextEditingController(
      text: profile.favoriteArtist == 'Unknown' ||
              profile.favoriteArtist == 'Unknown Artist'
          ? ''
          : profile.favoriteArtist,
    );

    const suggestedGenres = <String>[
      'Acoustic',
      'Film Score',
      'Indie',
      'Pop',
      'Hip-Hop',
      'Lo-Fi',
      'Rock',
      'R&B',
    ];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final c = sheetContext.colors;
        final textTheme = Theme.of(sheetContext).textTheme;
        String? nameError;
        bool isSaving = false;

        InputDecoration fieldDecoration({
          required String label,
          required String hint,
          required IconData icon,
          String? prefixText,
          String? errorText,
        }) {
          return InputDecoration(
            labelText: label,
            hintText: hint,
            prefixText: prefixText,
            errorText: errorText,
            filled: true,
            fillColor: c.surfaceInput,
            prefixIcon: Icon(icon, size: 19, color: c.textSecondary),
            labelStyle: TextStyle(color: c.textSecondary, fontSize: 13.5),
            hintStyle: TextStyle(
              color: c.textSecondary.withValues(alpha: 0.65),
              fontSize: 14,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: c.borderSubtle),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: c.borderSubtle),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: c.accentCobalt, width: 1.5),
            ),
          );
        }

        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final viewInsets = MediaQuery.viewInsetsOf(ctx).bottom;
            final currentGenre = genreController.text.trim();
            final previewName = nameController.text.trim().isNotEmpty
                ? nameController.text.trim()
                : profile.displayName;
            final previewUser = userController.text.trim();

            return Container(
              margin: const EdgeInsets.only(top: 24),
              padding: EdgeInsets.fromLTRB(20, 10, 20, 20 + viewInsets),
              decoration: BoxDecoration(
                color: c.surfaceElevated,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
                border: Border(
                  top: BorderSide(color: c.borderSubtle),
                ),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Grab handle
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: c.textSecondary.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),

                    // Header
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Edit profile',
                                style: (textTheme.titleLarge ?? const TextStyle())
                                    .copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: c.textPrimary,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Personalize your Miee listener identity',
                                style: (textTheme.bodySmall ?? const TextStyle())
                                    .copyWith(
                                  color: c.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: Icon(
                            Icons.close_rounded,
                            color: c.textSecondary,
                          ),
                          tooltip: 'Close',
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // Live Avatar Preview Card
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.surfaceCard,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: c.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(2.5),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: c.accentCobalt,
                                width: 1.8,
                              ),
                            ),
                            child: ProfileAvatar(
                              imageUrl: profile.profilePicturePath,
                              fallbackInitials: previewName,
                              size: 48,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  previewName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.textPrimary,
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  previewUser.isNotEmpty
                                      ? '@$previewUser'
                                      : 'Add a @username',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.textSecondary,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              _showEditProfilePictureSheet(
                                context,
                                ref,
                                notifier,
                              );
                            },
                            style: TextButton.styleFrom(
                              backgroundColor: c.accentCobalt
                                  .withValues(alpha: 0.12),
                              foregroundColor: c.accentTint,
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                            ),
                            child: const Text(
                              'Photo',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Display Name
                    TextField(
                      controller: nameController,
                      textCapitalization: TextCapitalization.words,
                      onChanged: (_) {
                        setSheetState(() {
                          if (nameError != null &&
                              nameController.text.trim().isNotEmpty) {
                            nameError = null;
                          }
                        });
                      },
                      style: TextStyle(color: c.textPrimary, fontSize: 14.5),
                      decoration: fieldDecoration(
                        label: 'Display name',
                        hint: 'How should Miee call you?',
                        icon: Icons.person_outline_rounded,
                        errorText: nameError,
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Username
                    TextField(
                      controller: userController,
                      onChanged: (_) => setSheetState(() {}),
                      style: TextStyle(color: c.textPrimary, fontSize: 14.5),
                      decoration: fieldDecoration(
                        label: 'Username (optional)',
                        hint: 'yourhandle',
                        prefixText: '@',
                        icon: Icons.alternate_email_rounded,
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Favorite Genre
                    TextField(
                      controller: genreController,
                      onChanged: (_) => setSheetState(() {}),
                      style: TextStyle(color: c.textPrimary, fontSize: 14.5),
                      decoration: fieldDecoration(
                        label: 'Favorite genre',
                        hint: 'Acoustic, Film Score, Lo-Fi…',
                        icon: Icons.graphic_eq_rounded,
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Quick genre pills
                    SizedBox(
                      height: 34,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: suggestedGenres.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final genre = suggestedGenres[idx];
                          final isSelected = currentGenre.toLowerCase() ==
                              genre.toLowerCase();
                          return ChoiceChip(
                            label: Text(genre),
                            selected: isSelected,
                            onSelected: (_) {
                              setSheetState(() {
                                genreController.text = genre;
                              });
                            },
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            labelStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isSelected
                                  ? Colors.white
                                  : c.textSecondary,
                            ),
                            backgroundColor: c.surfaceCard,
                            selectedColor: c.accentCobalt,
                            side: BorderSide(
                              color: isSelected
                                  ? c.accentCobalt
                                  : c.borderSubtle,
                            ),
                            shape: const StadiumBorder(),
                          );
                        },
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Favorite Artist
                    TextField(
                      controller: artistController,
                      textCapitalization: TextCapitalization.words,
                      style: TextStyle(color: c.textPrimary, fontSize: 14.5),
                      decoration: fieldDecoration(
                        label: 'Favorite artist',
                        hint: 'Who do you replay the most?',
                        icon: Icons.mic_none_rounded,
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Primary Save Action
                    SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        onPressed: isSaving
                            ? null
                            : () async {
                                final trimmedName = nameController.text.trim();
                                if (trimmedName.isEmpty) {
                                  setSheetState(() {
                                    nameError = 'Display name is required';
                                  });
                                  return;
                                }
                                setSheetState(() => isSaving = true);
                                await notifier.updateProfile(
                                  displayName: trimmedName,
                                  username: userController.text.trim().isEmpty
                                      ? null
                                      : userController.text.trim(),
                                  profilePicturePath: profile.profilePicturePath,
                                  favoriteGenre:
                                      genreController.text.trim().isEmpty
                                          ? 'Unknown'
                                          : genreController.text.trim(),
                                  favoriteArtist:
                                      artistController.text.trim().isEmpty
                                          ? 'Unknown'
                                          : artistController.text.trim(),
                                );
                                if (sheetContext.mounted) {
                                  Navigator.pop(sheetContext);
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: c.accentCobalt,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: const StadiumBorder(),
                        ),
                        child: isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Save changes',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      nameController.dispose();
      userController.dispose();
      genreController.dispose();
      artistController.dispose();
    });
  }

  void _showAuthDialog(BuildContext context, WidgetRef ref, AuthController authNotifier, SyncManager syncManager) {
    final emailController = TextEditingController();
    final passwordController = TextEditingController();
    final nameController = TextEditingController(text: 'Miee User');
    bool isSignUp = false;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(isSignUp ? 'Create Cloud Account' : 'Connect to Cloud'),
          content: SingleChildScrollView(
            child: AutofillGroup(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isSignUp) ...[
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(labelText: 'Display Name'),
                      autofillHints: const [AutofillHints.name],
                    ),
                    const SizedBox(height: 8.0),
                  ],
                  TextField(
                    controller: emailController,
                    decoration: const InputDecoration(labelText: 'Email Address'),
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    autocorrect: false,
                  ),
                  const SizedBox(height: 8.0),
                  TextField(
                    controller: passwordController,
                    decoration: const InputDecoration(labelText: 'Password'),
                    obscureText: true,
                    autofillHints: isSignUp
                        ? const [AutofillHints.newPassword]
                        : const [AutofillHints.password],
                    autocorrect: false,
                  ),
                  const SizedBox(height: 16.0),
                  TextButton(
                    child: Text(isSignUp
                        ? 'Already have an account? Sign In'
                        : 'Don\'t have an account? Sign Up'),
                    onPressed: () {
                      setState(() {
                        isSignUp = !isSignUp;
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              child: const Text('Cancel'),
              onPressed: () {
                TextInput.finishAutofillContext(shouldSave: false);
                Navigator.pop(context);
              },
            ),
            TextButton(
              child: Text(isSignUp ? 'Sign Up' : 'Sign In'),
              onPressed: () async {
                final email = emailController.text.trim();
                final pass = passwordController.text.trim();
                if (email.isEmpty || pass.isEmpty) return;

                Navigator.pop(context);
                
                final messenger = ScaffoldMessenger.of(context);
                bool success = false;
                if (isSignUp) {
                  success = await authNotifier.signUp(email, pass, nameController.text.trim());
                } else {
                  success = await authNotifier.signIn(email, pass);
                }

                if (success) {
                  TextInput.finishAutofillContext(shouldSave: true);
                  // Run full remote download on sign in
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Account connected successfully! Loading cloud backup...')),
                  );
                  await syncManager.downloadAllRemoteData();
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Cloud backup restored successfully!')),
                  );
                } else {
                  TextInput.finishAutofillContext(shouldSave: false);
                  final error = ref.read(authControllerProvider).errorMessage ?? 'Unknown error';
                  if (!context.mounted) return;
                  await showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Connection Failed'),
                      content: Text(error),
                      actions: [
                        TextButton(
                          child: const Text('OK'),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSignOutDialog(BuildContext context, AuthController authNotifier, SyncManager syncManager) {
    bool isSigningOut = false;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Sign Out?'),
          content: isSigningOut
              ? const Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Text('Uploading changes and signing out...'),
                    ),
                  ],
                )
              : const Text(
                  'Before logging out, all pending changes will be uploaded to the cloud backup. '
                  'Your local cache data will be kept intact on this device.',
                ),
          actions: isSigningOut
              ? null
              : [
                  TextButton(
                    child: const Text('Cancel'),
                    onPressed: () => Navigator.pop(dialogCtx),
                  ),
                  TextButton(
                    child: const Text('Sign Out', style: TextStyle(color: Colors.red)),
                    onPressed: () async {
                      setDialogState(() {
                        isSigningOut = true;
                      });
                      try {
                        // 1. Upload local changes before signing out (with 4-second timeout for offline safety)
                        await syncManager.replayOfflineQueue().timeout(
                          const Duration(seconds: 4),
                          onTimeout: () => debugPrint('[ProfilePage] Sync timed out during sign out, continuing.'),
                        );

                        // 2. Perform real authentication sign out
                        await authNotifier.signOut();

                        if (dialogCtx.mounted) {
                          Navigator.pop(dialogCtx);
                        }
                        if (context.mounted) {
                          context.go('/login');
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Signed out successfully.')),
                          );
                        }
                      } catch (e) {
                        if (dialogCtx.mounted) {
                          setDialogState(() {
                            isSigningOut = false;
                          });
                        }
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Sign out failed: ${e.toString().replaceFirst('Exception: ', '')}'),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      }
                    },
                  ),
                ],
        ),
      ),
    );
  }

  int _parseDurationToSeconds(String durationStr) {
    final parts = durationStr.split(':');
    if (parts.length == 2) {
      final mins = int.tryParse(parts[0]) ?? 0;
      final secs = int.tryParse(parts[1]) ?? 0;
      return mins * 60 + secs;
    }
    return 0;
  }
}
