import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import 'profile_avatar.dart';

/// Recreated Nordic Cobalt Floating Bottom Navigation Dock.
///
/// Exactly reproduces the reference design across all screens:
/// 1. Home
/// 2. Search
/// 3. Central elevated circular Electric Cobalt Play/Pause button (opens Now Playing)
/// 4. Library (/playlists)
/// 5. Profile (/profile)
class BottomNavigation extends StatelessWidget {
  /// The index of the currently selected tab:
  /// 0 = Home, 1 = Search, 3 = Library, 4 = Profile
  final int currentIndex;

  /// Callback when a tab is tapped.
  final ValueChanged<int> onTap;

  /// Callback when the central elevated play button is tapped.
  final VoidCallback? onCenterPlayTap;

  /// Callback when the central elevated play button is long-pressed (toggles play/pause).
  final VoidCallback? onCenterPlayLongPress;

  /// Whether audio is actively playing (controls play vs pause icon on the center button).
  final bool isPlaying;

  /// Optional user avatar URL/path for the Instagram-style Profile tab.
  final String? profileImageUrl;

  /// Optional user name/initials fallback for the circular Profile avatar.
  final String? profileInitials;

  const BottomNavigation({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.onCenterPlayTap,
    this.onCenterPlayLongPress,
    this.isPlaying = false,
    this.profileImageUrl,
    this.profileInitials,
  });

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Padding(
      padding: EdgeInsets.only(
        left: 20.0,
        right: 20.0,
        bottom: bottomPadding > 0 ? bottomPadding : 14.0,
      ),
      child: SizedBox(
        height: 64.0,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            // ── Floating Dock Container ──────────────────────────────────
            Container(
              height: 56.0,
              decoration: BoxDecoration(
                color: context.colors.surfaceElevated,
                borderRadius: BorderRadius.circular(28.0),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: context.isDarkMode ? 0.35 : 0.08),
                    blurRadius: 20.0,
                    offset: const Offset(0, 6),
                  ),
                ],
                border: Border.all(
                  color: context.colors.borderSubtle.withValues(alpha: 0.8),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  // Tab 0: Home
                  Expanded(
                    child: _buildNavItem(
                      context,
                      index: 0,
                      icon: currentIndex == 0
                          ? Icons.home_rounded
                          : Icons.home_outlined,
                      isActive: currentIndex == 0,
                      tooltip: 'Home',
                    ),
                  ),

                  // Tab 1: Search
                  Expanded(
                    child: _buildNavItem(
                      context,
                      index: 1,
                      icon: Icons.search_rounded,
                      isActive: currentIndex == 1,
                      tooltip: 'Search',
                    ),
                  ),

                  // Spacer for center elevated button
                  const SizedBox(width: 58.0),

                  // Tab 3: Library
                  Expanded(
                    child: _buildNavItem(
                      context,
                      index: 3,
                      icon: currentIndex == 3
                          ? Icons.queue_music_rounded
                          : Icons.queue_music_outlined,
                      isActive: currentIndex == 3,
                      tooltip: 'Library',
                    ),
                  ),

                  // Tab 4: Profile (Instagram-style circular avatar with active ring)
                  Expanded(
                    child: _buildProfileNavItem(
                      context,
                      isActive: currentIndex == 4,
                    ),
                  ),
                ],
              ),
            ),

            // ── Center Elevated Circular Cobalt Play/Pause Button ─────────
            Positioned(
              top: -6.0,
              child: GestureDetector(
                onTap: onCenterPlayTap ?? () => onTap(2),
                onLongPress: onCenterPlayLongPress,
                child: Container(
                  width: 52.0,
                  height: 52.0,
                  decoration: BoxDecoration(
                    color: context.colors.accentCobalt,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: context.colors.accentCobalt.withValues(alpha: 0.35),
                        blurRadius: 12.0,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Icon(
                      isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: context.colors.onPrimary,
                      size: 28.0,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileNavItem(
    BuildContext context, {
    required bool isActive,
  }) {
    final hasAvatar =
        (profileImageUrl != null && profileImageUrl!.trim().isNotEmpty) ||
            (profileInitials != null && profileInitials!.trim().isNotEmpty);

    if (!hasAvatar) {
      return _buildNavItem(
        context,
        index: 4,
        icon: isActive ? Icons.person_rounded : Icons.person_outline_rounded,
        isActive: isActive,
        tooltip: 'Profile',
      );
    }

    final c = context.colors;
    return Tooltip(
      message: 'Profile',
      child: GestureDetector(
        onTap: () => onTap(4),
        behavior: HitTestBehavior.opaque,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.all(2.0),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: isActive
                    ? c.accentTint
                    : c.borderSubtle.withValues(alpha: 0.7),
                width: isActive ? 1.8 : 1.0,
              ),
            ),
            child: ProfileAvatar(
              imageUrl: profileImageUrl,
              fallbackInitials: profileInitials,
              size: 24.0,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(
    BuildContext context, {
    required int index,
    required IconData icon,
    required bool isActive,
    String? tooltip,
  }) {
    final c = context.colors;
    final item = GestureDetector(
      onTap: () => onTap(index),
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: Icon(
          icon,
          size: 24.0,
          color: isActive ? c.accentTint : c.textSecondary,
        ),
      ),
    );

    if (tooltip != null && tooltip.isNotEmpty) {
      return Tooltip(message: tooltip, child: item);
    }
    return item;
  }
}
