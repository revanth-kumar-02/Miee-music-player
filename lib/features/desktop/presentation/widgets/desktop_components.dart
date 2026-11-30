import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';

/// Shared page heading used across redesigned desktop views.
class DesktopPageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;

  const DesktopPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: MidnightVelvetTokens.desktopTextPrimary,
                  height: 1.15,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    color: MidnightVelvetTokens.desktopTextSecondary,
                    height: 1.3,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 16),
          trailing!,
        ],
      ],
    );
  }
}

/// Consistent section header with optional right-aligned action link.
class DesktopSectionHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  const DesktopSectionHeader({
    super.key,
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          title,
          style: GoogleFonts.inter(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.25,
            color: MidnightVelvetTokens.desktopTextPrimary,
          ),
        ),
        if (actionLabel != null && onAction != null)
          InkWell(
            onTap: onAction,
            borderRadius: BorderRadius.circular(6),
            hoverColor: MidnightVelvetTokens.desktopSurfaceHover,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                actionLabel!,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: MidnightVelvetTokens.desktopTextSecondary,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Solid opaque square-artwork card for tracks, albums, and daily mixes.
class DesktopArtworkCard extends StatefulWidget {
  final Widget artwork;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final double? width;
  final Widget? topRightBadge;

  const DesktopArtworkCard({
    super.key,
    required this.artwork,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.width,
    this.topRightBadge,
  });

  @override
  State<DesktopArtworkCard> createState() => _DesktopArtworkCardState();
}

class _DesktopArtworkCardState extends State<DesktopArtworkCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final card = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: _hovered
                ? MidnightVelvetTokens.desktopSurfaceHover
                : MidnightVelvetTokens.desktopSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered
                  ? MidnightVelvetTokens.desktopBorderStrong
                  : MidnightVelvetTokens.desktopBorder,
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: widget.artwork,
                    ),
                    if (widget.topRightBadge != null)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: widget.topRightBadge!,
                      ),
                    if (_hovered)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: const BoxDecoration(
                            color: MidnightVelvetTokens.desktopChampagne,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            size: 20,
                            color: MidnightVelvetTokens.desktopOnAccent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                widget.title,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: MidnightVelvetTokens.desktopTextPrimary,
                  letterSpacing: -0.1,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                widget.subtitle,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w400,
                  color: MidnightVelvetTokens.desktopTextSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );

    if (widget.width != null) {
      return SizedBox(width: widget.width, child: card);
    }
    return card;
  }
}

/// Compact horizontal solid card for playlists and quick-explore rows.
class DesktopPlaylistCard extends StatefulWidget {
  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  const DesktopPlaylistCard({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.trailing,
  });

  @override
  State<DesktopPlaylistCard> createState() => _DesktopPlaylistCardState();
}

class _DesktopPlaylistCardState extends State<DesktopPlaylistCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _hovered
                ? MidnightVelvetTokens.desktopSurfaceHover
                : MidnightVelvetTokens.desktopSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered
                  ? MidnightVelvetTokens.desktopBorderStrong
                  : MidnightVelvetTokens.desktopBorder,
              width: 1,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(width: 48, height: 48, child: widget.leading),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      widget.title,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: MidnightVelvetTokens.desktopTextPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: MidnightVelvetTokens.desktopTextSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (widget.trailing != null) ...[
                const SizedBox(width: 10),
                widget.trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Consistent circular artist portrait card with restrained champagne hover rim.
class DesktopArtistCard extends StatefulWidget {
  final Widget avatar;
  final String name;
  final String subtitle;
  final double avatarSize;
  final double cardWidth;
  final VoidCallback onTap;
  final VoidCallback? onPlayTap;

  const DesktopArtistCard({
    super.key,
    required this.avatar,
    required this.name,
    this.subtitle = 'Artist',
    this.avatarSize = 112,
    this.cardWidth = 128,
    required this.onTap,
    this.onPlayTap,
  });

  @override
  State<DesktopArtistCard> createState() => _DesktopArtistCardState();
}

class _DesktopArtistCardState extends State<DesktopArtistCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: widget.cardWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: widget.avatarSize,
                height: widget.avatarSize,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: widget.avatarSize,
                      height: widget.avatarSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: MidnightVelvetTokens.desktopSurface,
                        border: Border.all(
                          color: _hovered
                              ? MidnightVelvetTokens.desktopChampagne
                              : MidnightVelvetTokens.desktopBorder,
                          width: _hovered ? 1.5 : 1.0,
                        ),
                      ),
                      child: ClipOval(child: widget.avatar),
                    ),
                    if (widget.onPlayTap != null)
                      Positioned(
                        right: 2,
                        bottom: 2,
                        child: InkWell(
                          onTap: widget.onPlayTap,
                          customBorder: const CircleBorder(),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: MidnightVelvetTokens.desktopChampagne,
                            ),
                            child: const Icon(
                              Icons.play_arrow_rounded,
                              size: 18,
                              color: MidnightVelvetTokens.desktopOnAccent,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                widget.name,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: MidnightVelvetTokens.desktopTextPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 2),
              Text(
                widget.subtitle,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: MidnightVelvetTokens.desktopTextMuted,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Crisp rectangular filter bar used across Home and Search Studio.
class DesktopFilterBar extends StatelessWidget {
  final List<String> filters;
  final String selected;
  final ValueChanged<String> onSelected;

  const DesktopFilterBar({
    super.key,
    required this.filters,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: filters.map((filter) {
        final isSelected = filter == selected;
        return InkWell(
          onTap: () => onSelected(filter),
          borderRadius: BorderRadius.circular(8),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: isSelected
                  ? MidnightVelvetTokens.desktopSurfaceElevated
                  : MidnightVelvetTokens.desktopSurface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected
                    ? MidnightVelvetTokens.desktopChampagne
                    : MidnightVelvetTokens.desktopBorder,
                width: 1,
              ),
            ),
            child: Text(
              filter,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                color: isSelected
                    ? MidnightVelvetTokens.desktopChampagne
                    : MidnightVelvetTokens.desktopTextSecondary,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

/// Solid desktop search input field with optional clear button and shortcut hint.
class DesktopSearchField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback? onClear;
  final bool showClear;

  const DesktopSearchField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.onChanged,
    required this.onSubmitted,
    this.onClear,
    this.showClear = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.desktopCanvas,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: focusNode.hasFocus
              ? MidnightVelvetTokens.desktopChampagne
              : MidnightVelvetTokens.desktopBorderStrong,
          width: 1,
        ),
      ),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: true,
        style: GoogleFonts.inter(
          fontSize: 14,
          color: MidnightVelvetTokens.desktopTextPrimary,
        ),
        cursorColor: MidnightVelvetTokens.desktopChampagne,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: GoogleFonts.inter(
            fontSize: 13.5,
            color: MidnightVelvetTokens.desktopTextMuted,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 19,
            color: MidnightVelvetTokens.desktopTextSecondary,
          ),
          suffixIcon: showClear && onClear != null
              ? IconButton(
                  tooltip: 'Clear search',
                  onPressed: onClear,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: MidnightVelvetTokens.desktopTextSecondary,
                  ),
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 11),
        ),
      ),
    );
  }
}

/// Compact empty, loading, or error container shared across desktop views.
class DesktopStateBox extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isLoading;

  const DesktopStateBox({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.desktopSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: MidnightVelvetTokens.desktopBorder),
      ),
      child: Row(
        children: [
          if (isLoading)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: MidnightVelvetTokens.desktopChampagne,
              ),
            )
          else if (icon != null)
            Icon(
              icon,
              size: 24,
              color: MidnightVelvetTokens.desktopChampagne,
            ),
          if (isLoading || icon != null) const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: MidnightVelvetTokens.desktopTextPrimary,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: MidnightVelvetTokens.desktopTextSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: onAction,
              style: OutlinedButton.styleFrom(
                foregroundColor: MidnightVelvetTokens.desktopChampagne,
                side: const BorderSide(
                  color: MidnightVelvetTokens.desktopBorderStrong,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}
