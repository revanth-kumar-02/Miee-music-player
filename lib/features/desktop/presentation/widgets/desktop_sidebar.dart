import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import 'left_console_rail.dart';

/// Solid, compact desktop navigation rail (`64px` wide) with restrained
/// champagne active indicators and anchored utility/account actions.
class DesktopSidebar extends ConsumerWidget {
  final DesktopNavSection activeSection;
  final ValueChanged<DesktopNavSection> onSectionChanged;
  final VoidCallback? onLogout;

  const DesktopSidebar({
    super.key,
    required this.activeSection,
    required this.onSectionChanged,
    this.onLogout,
  });

  static const double sidebarWidth = 64.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      width: sidebarWidth,
      height: double.infinity,
      decoration: const BoxDecoration(
        color: MidnightVelvetTokens.desktopSidebar,
        border: Border(
          right: BorderSide(
            color: MidnightVelvetTokens.desktopBorder,
            width: 1.0,
          ),
        ),
      ),
      child: Column(
        children: [
          const SizedBox(height: 22),

          // ── Brand Wordmark ─────────────────────────────────────────
          Text(
            'Miee',
            style: GoogleFonts.inter(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: MidnightVelvetTokens.desktopChampagne,
              letterSpacing: -0.3,
            ),
          ),

          const SizedBox(height: 36),

          // ── Primary Discovery & Playback Navigation ────────────────
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _buildNavItem(
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home_rounded,
                  section: DesktopNavSection.dashboard,
                  tooltip: 'Dashboard',
                ),
                const SizedBox(height: 8),
                _buildNavItem(
                  icon: Icons.grid_view_outlined,
                  activeIcon: Icons.grid_view_rounded,
                  section: DesktopNavSection.cratesAndMixes,
                  tooltip: 'Crates & Mixes',
                ),
                const SizedBox(height: 8),
                _buildNavItem(
                  icon: Icons.bar_chart_rounded,
                  activeIcon: Icons.bar_chart_rounded,
                  section: DesktopNavSection.nowSpinning,
                  tooltip: 'Studio Now Spinning',
                ),
                const SizedBox(height: 8),
                _buildNavItem(
                  icon: Icons.search_rounded,
                  activeIcon: Icons.search_rounded,
                  section: DesktopNavSection.search,
                  tooltip: 'Search Studio',
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Divider(
                    height: 1,
                    thickness: 1,
                    color: MidnightVelvetTokens.desktopBorder,
                  ),
                ),
                _buildNavItem(
                  icon: Icons.queue_music_rounded,
                  activeIcon: Icons.queue_music_rounded,
                  section: DesktopNavSection.heavyRotation,
                  tooltip: 'Heavy Rotation',
                ),
                const SizedBox(height: 8),
                _buildNavItem(
                  icon: Icons.folder_outlined,
                  activeIcon: Icons.folder_rounded,
                  section: DesktopNavSection.studioCatalog,
                  tooltip: 'Studio Catalog',
                ),
              ],
            ),
          ),

          // ── Bottom Utility & Account Group ─────────────────────────
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Divider(
              height: 1,
              thickness: 1,
              color: MidnightVelvetTokens.desktopBorder,
            ),
          ),
          _buildNavItem(
            icon: Icons.settings_outlined,
            activeIcon: Icons.settings_rounded,
            section: DesktopNavSection.settings,
            tooltip: 'Settings',
          ),
          const SizedBox(height: 8),
          _buildUtilityItem(
            icon: Icons.info_outline_rounded,
            tooltip: 'System Info & Diagnostics',
            hasBadge: false,
            onTap: () => onSectionChanged(DesktopNavSection.settings),
          ),
          const SizedBox(height: 8),
          _buildUtilityItem(
            icon: Icons.logout_rounded,
            tooltip: 'Disconnect Session',
            hasBadge: false,
            onTap: onLogout ?? () {},
          ),
          const SizedBox(height: 18),
        ],
      ),
    );
  }

  Widget _buildNavItem({
    required IconData icon,
    required IconData activeIcon,
    required DesktopNavSection section,
    required String tooltip,
  }) {
    final isSelected = activeSection == section;

    return Stack(
      alignment: Alignment.centerLeft,
      children: [
        if (isSelected)
          Positioned(
            left: 0,
            child: Container(
              width: 3,
              height: 20,
              decoration: const BoxDecoration(
                color: MidnightVelvetTokens.desktopChampagne,
                borderRadius: BorderRadius.horizontal(
                  right: Radius.circular(2),
                ),
              ),
            ),
          ),
        Center(
          child: Tooltip(
            message: tooltip,
            waitDuration: const Duration(milliseconds: 400),
            child: InkWell(
              onTap: () => onSectionChanged(section),
              borderRadius: BorderRadius.circular(8),
              hoverColor: MidnightVelvetTokens.desktopSurfaceHover,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 44,
                height: 36,
                decoration: BoxDecoration(
                  color: isSelected
                      ? MidnightVelvetTokens.desktopSurfaceElevated
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: Icon(
                    isSelected ? activeIcon : icon,
                    size: 18,
                    color: isSelected
                        ? MidnightVelvetTokens.desktopChampagne
                        : MidnightVelvetTokens.textMuted,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUtilityItem({
    required IconData icon,
    required String tooltip,
    required bool hasBadge,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9.5),
        hoverColor: const Color(0x14FFFFFF),
        child: SizedBox(
          width: 48,
          height: 32,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(
                icon,
                size: 16.5,
                color: const Color(0xFF78716C),
              ),
              if (hasBadge)
                Positioned(
                  top: 7,
                  right: 9,
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: const BoxDecoration(
                      color: Color(0xFFE5A96A),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x40E5A96A),
                          blurRadius: 4,
                          spreadRadius: 1,
                        ),
                      ],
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
