import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../shared/widgets/profile_avatar.dart';
import '../../../auth/providers/auth_providers.dart';
import '../../../library/providers/library_providers.dart';
import '../../../playlists/domain/playlist_model.dart';
import '../../../playlists/presentation/widgets/create_playlist_dialog.dart';
import '../../../playlists/providers/playlist_providers.dart';
import '../../../profile/providers/profile_providers.dart';

/// Solid Midnight Velvet desktop navigation rail (`220px` expanded at `>=1200px`,
/// `68px` compact at `900-1199px`, `64px` compact at `<900px`).
class DesktopSidebar extends ConsumerWidget {
  final String currentPath;
  final bool isExpanded;
  final double? railWidth;
  final VoidCallback? onSearchTap;
  final VoidCallback? onLogout;

  const DesktopSidebar({
    super.key,
    this.currentPath = '/',
    this.isExpanded = true,
    this.railWidth,
    this.onSearchTap,
    this.onLogout,
  });

  static const double expandedWidth = 220.0;
  static const double compactWidth = 68.0;
  static const double narrowWidth = 64.0;

  void _navigateTo(BuildContext context, String path) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go(path);
    }
  }

  bool _matchesPlaylistId(String id) {
    if (!currentPath.startsWith('/playlist/')) return false;
    if (currentPath == '/playlist/$id') return true;
    final rawSegment = currentPath.substring('/playlist/'.length);
    if (rawSegment.isEmpty) return false;
    return rawSegment == id || Uri.decodeComponent(rawSegment) == id;
  }

  bool _isPrimaryActive(
    String destination,
    List<PlaylistModel> pinnedPlaylists,
  ) {
    switch (destination) {
      case '/home':
        return currentPath == '/home' || currentPath == '/';
      case '/search':
        return currentPath == '/search';
      case '/local-songs':
        return currentPath == '/local-songs' ||
            currentPath == '/albums' ||
            currentPath.startsWith('/album/') ||
            currentPath == '/artists' ||
            currentPath.startsWith('/artist/') ||
            currentPath == '/genres' ||
            currentPath.startsWith('/genre/');
      case '/playlists':
        final isPinnedSelected =
            isExpanded && pinnedPlaylists.any((p) => _matchesPlaylistId(p.id));
        return currentPath == '/playlists' ||
            currentPath.startsWith('/online-playlist/') ||
            (currentPath.startsWith('/playlist/') && !isPinnedSelected);
      case '/liked-songs':
        return currentPath == '/liked-songs';
      case '/history':
        return currentPath == '/history';
      case '/rooms':
        return currentPath.startsWith('/rooms');
      case '/profile':
        return currentPath == '/profile';
      case '/settings':
        return currentPath == '/settings' ||
            currentPath == '/favourite-artists' ||
            currentPath == '/about-miee' ||
            currentPath == '/legal';
      default:
        return currentPath == destination;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final effectiveWidth =
        railWidth ?? (isExpanded ? expandedWidth : compactWidth);
    final favoritesCount = ref.watch(favoritesProvider).length;
    final playlists = ref.watch(allPlaylistsProvider);
    final pinnedPlaylists = playlists.take(6).toList();
    final userProfile = ref.watch(currentUserProfileProvider);
    final authUser = ref.watch(currentAuthUserProvider);

    final displayName = userProfile?.displayName.trim() ?? '';
    final initials = displayName.isNotEmpty
        ? displayName[0].toUpperCase()
        : (authUser?.email.isNotEmpty == true
            ? authUser!.email[0].toUpperCase()
            : 'M');

    return Container(
      width: effectiveWidth,
      height: double.infinity,
      decoration: const BoxDecoration(
        color: MidnightVelvetTokens.surfaceSidebar,
        border: Border(
          right: BorderSide(
            color: MidnightVelvetTokens.borderSubtle,
            width: 1.0,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Brand Header ────────────────────────────────────────────
          Padding(
            padding: EdgeInsets.fromLTRB(
              isExpanded ? 16 : 0,
              20,
              isExpanded ? 16 : 0,
              18,
            ),
            child: isExpanded
                ? Row(
                    children: [
                      _buildBrandIcon(),
                      const SizedBox(width: 10),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: 'miee',
                              style: GoogleFonts.newsreader(
                                fontSize: 21,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.4,
                                color: MidnightVelvetTokens.textPrimary,
                                height: 1.0,
                              ),
                            ),
                            TextSpan(
                              text: '.',
                              style: GoogleFonts.newsreader(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                                color: MidnightVelvetTokens.velvetCrimson,
                                height: 1.0,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : Center(child: _buildBrandIcon()),
          ),

          // ── Primary Navigation & Pinned Playlists ───────────────────
          Expanded(
            child: ListView(
              padding: EdgeInsets.symmetric(horizontal: isExpanded ? 10 : 8),
              children: [
                _SidebarNavItem(
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home_rounded,
                  label: 'Listen Now',
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/home', pinnedPlaylists),
                  onTap: () => _navigateTo(context, '/home'),
                ),
                const SizedBox(height: 2),
                _SidebarNavItem(
                  icon: Icons.search_rounded,
                  activeIcon: Icons.search_rounded,
                  label: 'Search',
                  tooltipOverride: 'Search (Ctrl+K)',
                  trailingBadge: isExpanded
                      ? const _SidebarKeycap(text: 'Ctrl+K')
                      : null,
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/search', pinnedPlaylists),
                  onTap: () {
                    if (onSearchTap != null) {
                      onSearchTap!();
                    } else {
                      _navigateTo(context, '/search');
                    }
                  },
                ),
                const SizedBox(height: 2),
                _SidebarNavItem(
                  icon: Icons.library_music_outlined,
                  activeIcon: Icons.library_music_rounded,
                  label: 'Library',
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/local-songs', pinnedPlaylists),
                  onTap: () => _navigateTo(context, '/local-songs'),
                ),
                const SizedBox(height: 2),
                _SidebarNavItem(
                  icon: Icons.queue_music_outlined,
                  activeIcon: Icons.queue_music_rounded,
                  label: 'Playlists & Mixes',
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/playlists', pinnedPlaylists),
                  onTap: () => _navigateTo(context, '/playlists'),
                ),
                const SizedBox(height: 2),
                _SidebarNavItem(
                  icon: Icons.favorite_border_rounded,
                  activeIcon: Icons.favorite_rounded,
                  label: 'Favorites',
                  trailingBadge: isExpanded && favoritesCount > 0
                      ? _SidebarCountBadge(count: favoritesCount)
                      : null,
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/liked-songs', pinnedPlaylists),
                  onTap: () => _navigateTo(context, '/liked-songs'),
                ),
                const SizedBox(height: 2),
                _SidebarNavItem(
                  icon: Icons.history_rounded,
                  activeIcon: Icons.history_rounded,
                  label: 'History',
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/history', pinnedPlaylists),
                  onTap: () => _navigateTo(context, '/history'),
                ),
                const SizedBox(height: 2),
                _SidebarNavItem(
                  icon: Icons.group_outlined,
                  activeIcon: Icons.group_rounded,
                  label: 'Listen Together',
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/rooms', pinnedPlaylists),
                  onTap: () => _navigateTo(context, '/rooms'),
                ),

                if (isExpanded) ...[
                  const SizedBox(height: 18),
                  const Divider(
                    height: 1,
                    thickness: 1,
                    color: MidnightVelvetTokens.borderSubtle,
                  ),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'PLAYLISTS',
                            style: MidnightVelvetTokens.labelMicro,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Tooltip(
                          message: 'Create Playlist',
                          child: InkWell(
                            onTap: () async {
                              final newId =
                                  await showCreatePlaylistDialog(context);
                              if (newId != null && context.mounted) {
                                ref.invalidate(userPlaylistsProvider);
                                _navigateTo(context, '/playlist/$newId');
                              }
                            },
                            borderRadius: BorderRadius.circular(
                              MidnightVelvetTokens.radiusXs,
                            ),
                            hoverColor: MidnightVelvetTokens.surfaceElevated,
                            child: const SizedBox(
                              width: 24,
                              height: 24,
                              child: Icon(
                                Icons.add_rounded,
                                size: 17,
                                color: MidnightVelvetTokens.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (pinnedPlaylists.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Text(
                        'No playlists yet',
                        style: MidnightVelvetTokens.bodySmall.copyWith(
                          color: MidnightVelvetTokens.textMuted,
                        ),
                      ),
                    )
                  else
                    ...pinnedPlaylists.map(
                          (playlist) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: _PinnedPlaylistItem(
                              playlist: playlist,
                              isSelected: _matchesPlaylistId(playlist.id),
                              onTap: () => _navigateTo(
                                context,
                                '/playlist/${playlist.id}',
                              ),
                            ),
                          ),
                        ),
                ],
              ],
            ),
          ),

          // ── Footer Utility & Account Group ──────────────────────────
          const Divider(
            height: 1,
            thickness: 1,
            color: MidnightVelvetTokens.borderSubtle,
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              isExpanded ? 10 : 8,
              8,
              isExpanded ? 10 : 8,
              12,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SidebarProfileItem(
                  avatarUrl: userProfile?.avatarUrl,
                  initials: initials,
                  displayName: displayName.isNotEmpty
                      ? displayName
                      : (authUser != null ? 'Profile' : 'Guest Profile'),
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/profile', pinnedPlaylists),
                  onTap: () => _navigateTo(context, '/profile'),
                ),
                const SizedBox(height: 2),
                _SidebarNavItem(
                  icon: Icons.settings_outlined,
                  activeIcon: Icons.settings_rounded,
                  label: 'Settings',
                  isExpanded: isExpanded,
                  isSelected: _isPrimaryActive('/settings', pinnedPlaylists),
                  onTap: () => _navigateTo(context, '/settings'),
                ),
                const SizedBox(height: 2),
                _SidebarNavItem(
                  icon: authUser != null
                      ? Icons.logout_rounded
                      : Icons.login_rounded,
                  activeIcon: authUser != null
                      ? Icons.logout_rounded
                      : Icons.login_rounded,
                  label: authUser != null ? 'Sign Out' : 'Sign In',
                  isExpanded: isExpanded,
                  isSelected: false,
                  onTap: () {
                    if (authUser != null) {
                      onLogout?.call();
                    } else {
                      ref.read(guestModeProvider.notifier).state = false;
                      _navigateTo(context, '/login');
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrandIcon() {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.velvetCrimson,
        borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
      ),
      child: const Center(
        child: Icon(
          Icons.graphic_eq_rounded,
          size: 15,
          color: MidnightVelvetTokens.onAccent,
        ),
      ),
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final String? tooltipOverride;
  final Widget? trailingBadge;
  final bool isExpanded;
  final bool isSelected;
  final VoidCallback onTap;

  const _SidebarNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.tooltipOverride,
    this.trailingBadge,
    required this.isExpanded,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _pressed
        ? MidnightVelvetTokens.surfaceActive
        : widget.isSelected || _hovered
            ? MidnightVelvetTokens.surfaceElevated
            : Colors.transparent;

    final itemContent = FocusableActionDetector(
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 75 : 110),
          curve: Curves.easeOutCubic,
          height: 36,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
            border: Border.all(
              color: _focused
                  ? MidnightVelvetTokens.borderFocus
                  : Colors.transparent,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (widget.isSelected)
                Positioned(
                  left: 0,
                  child: Container(
                    width: 3,
                    height: 18,
                    decoration: BoxDecoration(
                      color: MidnightVelvetTokens.velvetCrimson,
                      borderRadius: BorderRadius.circular(
                        MidnightVelvetTokens.radiusXs,
                      ),
                    ),
                  ),
                ),
              if (widget.isExpanded)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      Icon(
                        widget.isSelected ? widget.activeIcon : widget.icon,
                        size: 18,
                        color: widget.isSelected
                            ? MidnightVelvetTokens.textPrimary
                            : _hovered
                                ? MidnightVelvetTokens.textPrimary
                                : MidnightVelvetTokens.textSecondary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          widget.label,
                          style: MidnightVelvetTokens.bodyMedium.copyWith(
                            fontWeight: widget.isSelected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: widget.isSelected || _hovered
                                ? MidnightVelvetTokens.textPrimary
                                : MidnightVelvetTokens.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.trailingBadge != null) ...[
                        const SizedBox(width: 6),
                        widget.trailingBadge!,
                      ],
                    ],
                  ),
                )
              else
                Center(
                  child: Icon(
                    widget.isSelected ? widget.activeIcon : widget.icon,
                    size: 19,
                    color: widget.isSelected
                        ? MidnightVelvetTokens.velvetCrimson
                        : _hovered
                            ? MidnightVelvetTokens.textPrimary
                            : MidnightVelvetTokens.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (widget.isExpanded) {
      return itemContent;
    }

    return Tooltip(
      message: widget.tooltipOverride ?? widget.label,
      waitDuration: const Duration(milliseconds: 350),
      child: itemContent,
    );
  }
}

class _SidebarProfileItem extends StatefulWidget {
  final String? avatarUrl;
  final String initials;
  final String displayName;
  final bool isExpanded;
  final bool isSelected;
  final VoidCallback onTap;

  const _SidebarProfileItem({
    required this.avatarUrl,
    required this.initials,
    required this.displayName,
    required this.isExpanded,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_SidebarProfileItem> createState() => _SidebarProfileItemState();
}

class _SidebarProfileItemState extends State<_SidebarProfileItem> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _pressed
        ? MidnightVelvetTokens.surfaceActive
        : widget.isSelected || _hovered
            ? MidnightVelvetTokens.surfaceElevated
            : Colors.transparent;

    final content = FocusableActionDetector(
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 75 : 110),
          curve: Curves.easeOutCubic,
          height: 38,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
            border: Border.all(
              color: _focused
                  ? MidnightVelvetTokens.borderFocus
                  : Colors.transparent,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (widget.isSelected)
                Positioned(
                  left: 0,
                  child: Container(
                    width: 3,
                    height: 18,
                    decoration: BoxDecoration(
                      color: MidnightVelvetTokens.velvetCrimson,
                      borderRadius: BorderRadius.circular(
                        MidnightVelvetTokens.radiusXs,
                      ),
                    ),
                  ),
                ),
              if (widget.isExpanded)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      ProfileAvatar(
                        imageUrl: widget.avatarUrl,
                        size: 22,
                        fallbackInitials: widget.initials,
                        borderColor: MidnightVelvetTokens.borderStrong,
                        borderWidth: 1.0,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          widget.displayName,
                          style: MidnightVelvetTokens.bodyMedium.copyWith(
                            fontWeight: widget.isSelected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: widget.isSelected || _hovered
                                ? MidnightVelvetTokens.textPrimary
                                : MidnightVelvetTokens.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Center(
                  child: ProfileAvatar(
                    imageUrl: widget.avatarUrl,
                    size: 22,
                    fallbackInitials: widget.initials,
                    borderColor: widget.isSelected
                        ? MidnightVelvetTokens.velvetCrimson
                        : MidnightVelvetTokens.borderStrong,
                    borderWidth: 1.0,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (widget.isExpanded) return content;

    return Tooltip(
      message: widget.displayName,
      waitDuration: const Duration(milliseconds: 350),
      child: content,
    );
  }
}

class _PinnedPlaylistItem extends StatefulWidget {
  final PlaylistModel playlist;
  final bool isSelected;
  final VoidCallback onTap;

  const _PinnedPlaylistItem({
    required this.playlist,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_PinnedPlaylistItem> createState() => _PinnedPlaylistItemState();
}

class _PinnedPlaylistItemState extends State<_PinnedPlaylistItem> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _pressed
        ? MidnightVelvetTokens.surfaceActive
        : widget.isSelected || _hovered
            ? MidnightVelvetTokens.surfaceElevated
            : Colors.transparent;

    return FocusableActionDetector(
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 75 : 110),
          curve: Curves.easeOutCubic,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
            border: Border.all(
              color: _focused
                  ? MidnightVelvetTokens.borderFocus
                  : Colors.transparent,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.queue_music_rounded,
                size: 14,
                color: widget.isSelected
                    ? MidnightVelvetTokens.warmChampagne
                    : MidnightVelvetTokens.textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.playlist.name,
                  style: MidnightVelvetTokens.bodySmall.copyWith(
                    color: widget.isSelected || _hovered
                        ? MidnightVelvetTokens.textPrimary
                        : MidnightVelvetTokens.textSecondary,
                    fontWeight:
                        widget.isSelected ? FontWeight.w600 : FontWeight.w400,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${widget.playlist.songCount}',
                style: MidnightVelvetTokens.monoTime.copyWith(
                  fontSize: 10.5,
                  color: MidnightVelvetTokens.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarKeycap extends StatelessWidget {
  final String text;

  const _SidebarKeycap({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.surfaceRecessed,
        borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusXs),
        border: Border.all(
          color: MidnightVelvetTokens.borderSubtle,
          width: 1.0,
        ),
      ),
      child: Text(
        text,
        style: MidnightVelvetTokens.monoBadge.copyWith(
          fontSize: 9.5,
          color: MidnightVelvetTokens.textMuted,
        ),
      ),
    );
  }
}

class _SidebarCountBadge extends StatelessWidget {
  final int count;

  const _SidebarCountBadge({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.surfaceRecessed,
        borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusXs),
        border: Border.all(
          color: MidnightVelvetTokens.borderSubtle,
          width: 1.0,
        ),
      ),
      child: Text(
        '$count',
        style: MidnightVelvetTokens.monoBadge.copyWith(
          color: MidnightVelvetTokens.textSecondary,
        ),
      ),
    );
  }
}
