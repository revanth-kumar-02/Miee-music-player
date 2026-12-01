import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../shared/models/music_item.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';

/// Shared page heading used across redesigned Midnight Velvet desktop views.
class DesktopPageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget>? actions;

  const DesktopPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final hasActions = actions != null && actions!.isNotEmpty;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: MidnightVelvetTokens.pageTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: MidnightVelvetTokens.bodyMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        if (hasActions) ...[
          const SizedBox(width: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions!,
          ),
        ],
        if (trailing != null) ...[
          SizedBox(width: hasActions ? 8 : 16),
          trailing!,
        ],
      ],
    );
  }
}

/// Consistent section header with optional right-aligned action link.
class DesktopSectionHeader extends StatefulWidget {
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
  State<DesktopSectionHeader> createState() => _DesktopSectionHeaderState();
}

class _DesktopSectionHeaderState extends State<DesktopSectionHeader> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(
          child: Text(
            widget.title,
            style: MidnightVelvetTokens.sectionTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (widget.actionLabel != null && widget.onAction != null) ...[
          const SizedBox(width: 12),
          FocusableActionDetector(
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
                  widget.onAction?.call();
                  return null;
                },
              ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => _pressed = true),
              onTapCancel: () => setState(() => _pressed = false),
              onTapUp: (_) => setState(() => _pressed = false),
              onTap: widget.onAction,
              child: AnimatedContainer(
                duration: Duration(milliseconds: _pressed ? 75 : 110),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: _pressed
                      ? MidnightVelvetTokens.surfaceActive
                      : _hovered
                          ? MidnightVelvetTokens.surfaceElevated
                          : Colors.transparent,
                  borderRadius:
                      BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                  border: Border.all(
                    color: _focused
                        ? MidnightVelvetTokens.borderFocus
                        : Colors.transparent,
                    width: _focused ? 2.0 : 1.0,
                  ),
                ),
                child: Text(
                  widget.actionLabel!,
                  style: MidnightVelvetTokens.bodySmall.copyWith(
                    fontWeight: FontWeight.w500,
                    color: _hovered || _focused
                        ? MidnightVelvetTokens.textPrimary
                        : MidnightVelvetTokens.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Solid opaque 1:1 square-artwork card for tracks, albums, and daily mixes.
class DesktopArtworkCard extends StatefulWidget {
  final Widget? artwork;
  final MusicItem? item;
  final String? imageUrl;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final VoidCallback? onPlayTap;
  final double? width;
  final Widget? topRightBadge;
  final bool isPlaying;
  final bool isActive;

  const DesktopArtworkCard({
    super.key,
    this.artwork,
    this.item,
    this.imageUrl,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.onPlayTap,
    this.width,
    this.topRightBadge,
    this.isPlaying = false,
    this.isActive = false,
  });

  @override
  State<DesktopArtworkCard> createState() => _DesktopArtworkCardState();
}

class _DesktopArtworkCardState extends State<DesktopArtworkCard> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;
  bool _playHovered = false;
  bool _playPressed = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = widget.isActive
        ? MidnightVelvetTokens.velvetCrimsonTint
        : _pressed
            ? MidnightVelvetTokens.surfaceActive
            : _hovered
                ? MidnightVelvetTokens.surfaceElevated
                : MidnightVelvetTokens.surfacePrimary;

    final borderColor = _focused
        ? MidnightVelvetTokens.borderFocus
        : widget.isActive
            ? MidnightVelvetTokens.velvetCrimson
            : _hovered
                ? MidnightVelvetTokens.borderStrong
                : MidnightVelvetTokens.borderSubtle;

    final playAction = widget.onPlayTap ?? widget.onTap;
    final showPlayButton =
        playAction != null && (_hovered || widget.isPlaying || widget.isActive);

    final artworkChild = widget.artwork ??
        MieeArtworkImage(
          musicItem: widget.item,
          explicitUrl: widget.imageUrl,
          fit: BoxFit.cover,
        );

    final card = FocusableActionDetector(
      enabled: widget.onTap != null || playAction != null,
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      mouseCursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap != null
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 75 : 110),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusMd),
            border: Border.all(
              color: borderColor,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 1.0,
                child: Container(
                  decoration: BoxDecoration(
                    color: MidnightVelvetTokens.artworkFallbackBg,
                    borderRadius:
                        BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                    border: Border.all(
                      color: MidnightVelvetTokens.borderSubtle,
                      width: 1.0,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius:
                        BorderRadius.circular(MidnightVelvetTokens.radiusSm - 1),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        artworkChild,
                        if (widget.topRightBadge != null)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: widget.topRightBadge!,
                          ),
                        if (showPlayButton)
                          Positioned(
                            right: 8,
                            bottom: 8,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              onEnter: (_) =>
                                  setState(() => _playHovered = true),
                              onExit: (_) => setState(() {
                                _playHovered = false;
                                _playPressed = false;
                              }),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapDown: (_) =>
                                    setState(() => _playPressed = true),
                                onTapCancel: () =>
                                    setState(() => _playPressed = false),
                                onTapUp: (_) =>
                                    setState(() => _playPressed = false),
                                onTap: playAction,
                                child: AnimatedContainer(
                                  duration: Duration(
                                    milliseconds: _playPressed ? 75 : 110,
                                  ),
                                  curve: Curves.easeOutCubic,
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: _playPressed
                                        ? MidnightVelvetTokens
                                            .velvetCrimsonPressed
                                        : _playHovered
                                            ? MidnightVelvetTokens
                                                .velvetCrimsonHover
                                            : MidnightVelvetTokens
                                                .velvetCrimson,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    widget.isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 20,
                                    color: MidnightVelvetTokens.onAccent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                widget.title,
                style: MidnightVelvetTokens.cardTitle.copyWith(
                  color: widget.isActive
                      ? MidnightVelvetTokens.warmChampagne
                      : MidnightVelvetTokens.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                widget.subtitle,
                style: MidnightVelvetTokens.bodySmall,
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
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      enabled: widget.onTap != null,
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      mouseCursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap != null
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 75 : 110),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _pressed
                ? MidnightVelvetTokens.surfaceActive
                : _hovered
                    ? MidnightVelvetTokens.surfaceElevated
                    : MidnightVelvetTokens.surfacePrimary,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusMd),
            border: Border.all(
              color: _focused
                  ? MidnightVelvetTokens.borderFocus
                  : _hovered
                      ? MidnightVelvetTokens.borderStrong
                      : MidnightVelvetTokens.borderSubtle,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: MidnightVelvetTokens.artworkFallbackBg,
                  borderRadius:
                      BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                  border: Border.all(
                    color: MidnightVelvetTokens.borderSubtle,
                    width: 1.0,
                  ),
                ),
                child: ClipRRect(
                  borderRadius:
                      BorderRadius.circular(MidnightVelvetTokens.radiusSm - 1),
                  child: widget.leading,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      widget.title,
                      style: MidnightVelvetTokens.cardTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: MidnightVelvetTokens.bodySmall,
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
  final Widget? avatar;
  final String name;
  final String? subtitle;
  final String? imageUrl;
  final double size;
  final double? avatarSize;
  final double? cardWidth;
  final VoidCallback? onTap;
  final VoidCallback? onPlayTap;

  const DesktopArtistCard({
    super.key,
    this.avatar,
    required this.name,
    this.subtitle = 'Artist',
    this.imageUrl,
    this.size = 112,
    this.avatarSize,
    this.cardWidth,
    this.onTap,
    this.onPlayTap,
  });

  @override
  State<DesktopArtistCard> createState() => _DesktopArtistCardState();
}

class _DesktopArtistCardState extends State<DesktopArtistCard> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  Widget _buildInitialFallback(double diameter) {
    final trimmed = widget.name.trim();
    final initial = trimmed.isNotEmpty ? trimmed[0].toUpperCase() : '?';
    return Container(
      width: diameter,
      height: diameter,
      color: MidnightVelvetTokens.surfaceElevated,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: MidnightVelvetTokens.pageTitle.copyWith(
          color: MidnightVelvetTokens.textSecondary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveSize = widget.avatarSize ?? widget.size;
    final effectiveWidth = widget.cardWidth ?? (effectiveSize + 16);

    Widget portraitContent;
    if (widget.avatar != null) {
      portraitContent = widget.avatar!;
    } else if (widget.imageUrl != null && widget.imageUrl!.trim().isNotEmpty) {
      portraitContent = MieeArtworkImage(
        explicitUrl: widget.imageUrl,
        width: effectiveSize,
        height: effectiveSize,
        fit: BoxFit.cover,
        placeholder: _buildInitialFallback(effectiveSize),
        errorWidget: _buildInitialFallback(effectiveSize),
      );
    } else {
      portraitContent = _buildInitialFallback(effectiveSize);
    }

    return FocusableActionDetector(
      enabled: widget.onTap != null,
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      mouseCursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap != null
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 75 : 110),
          curve: Curves.easeOutCubic,
          width: effectiveWidth,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          decoration: BoxDecoration(
            color: _pressed
                ? MidnightVelvetTokens.surfaceActive
                : _hovered
                    ? MidnightVelvetTokens.surfaceElevated
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusMd),
            border: Border.all(
              color: _focused
                  ? MidnightVelvetTokens.borderFocus
                  : Colors.transparent,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: effectiveSize,
                height: effectiveSize,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      curve: Curves.easeOutCubic,
                      width: effectiveSize,
                      height: effectiveSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: MidnightVelvetTokens.surfaceElevated,
                        border: Border.all(
                          color: _focused
                              ? MidnightVelvetTokens.borderFocus
                              : _hovered
                                  ? MidnightVelvetTokens.warmChampagne
                                  : MidnightVelvetTokens.borderSubtle,
                          width: (_hovered || _focused) ? 1.5 : 1.0,
                        ),
                      ),
                      child: ClipOval(child: portraitContent),
                    ),
                    if (widget.onPlayTap != null)
                      Positioned(
                        right: 2,
                        bottom: 2,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: widget.onPlayTap,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: MidnightVelvetTokens.velvetCrimson,
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                                color: MidnightVelvetTokens.onAccent,
                              ),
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
                style: MidnightVelvetTokens.cardTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
              if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  widget.subtitle!,
                  style: MidnightVelvetTokens.bodySmall.copyWith(
                    color: MidnightVelvetTokens.textMuted,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Crisp rectangular filter bar used across Home and Search views.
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
        return _DesktopFilterTab(
          label: filter,
          isSelected: filter == selected,
          onTap: () => onSelected(filter),
        );
      }).toList(),
    );
  }
}

class _DesktopFilterTab extends StatefulWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _DesktopFilterTab({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_DesktopFilterTab> createState() => _DesktopFilterTabState();
}

class _DesktopFilterTabState extends State<_DesktopFilterTab> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _pressed
        ? MidnightVelvetTokens.surfaceActive
        : widget.isSelected || _hovered
            ? MidnightVelvetTokens.surfaceElevated
            : MidnightVelvetTokens.surfacePrimary;

    final borderColor = _focused
        ? MidnightVelvetTokens.borderFocus
        : widget.isSelected || _hovered
            ? MidnightVelvetTokens.borderStrong
            : MidnightVelvetTokens.borderSubtle;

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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
            border: Border.all(
              color: borderColor,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: Text(
            widget.label,
            style: MidnightVelvetTokens.bodySmall.copyWith(
              fontSize: 12.5,
              fontWeight: widget.isSelected ? FontWeight.w600 : FontWeight.w500,
              color: widget.isSelected || _hovered
                  ? MidnightVelvetTokens.textPrimary
                  : MidnightVelvetTokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Solid desktop search input field with dynamic focus border, clear button,
/// and optional keyboard shortcut hint keycap.
class DesktopSearchField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback? onClear;
  final bool showClear;
  final bool autofocus;
  final String? shortcutHint;

  const DesktopSearchField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.onChanged,
    required this.onSubmitted,
    this.onClear,
    this.showClear = false,
    this.autofocus = true,
    this.shortcutHint,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, child) {
        final hasFocus = focusNode.hasFocus;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          height: 44,
          decoration: BoxDecoration(
            color: MidnightVelvetTokens.surfaceRecessed,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusMd),
            border: Border.all(
              color: hasFocus
                  ? MidnightVelvetTokens.borderFocus
                  : MidnightVelvetTokens.borderSubtle,
              width: hasFocus ? 2.0 : 1.0,
            ),
          ),
          child: child,
        );
      },
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        style: MidnightVelvetTokens.bodyMedium.copyWith(
          fontSize: 13.5,
          color: MidnightVelvetTokens.textPrimary,
        ),
        cursorColor: MidnightVelvetTokens.warmChampagne,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: MidnightVelvetTokens.bodyMedium.copyWith(
            color: MidnightVelvetTokens.textMuted,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 19,
            color: MidnightVelvetTokens.textSecondary,
          ),
          suffixIcon: showClear && onClear != null
              ? IconButton(
                  tooltip: 'Clear search',
                  onPressed: onClear,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: MidnightVelvetTokens.textSecondary,
                  ),
                )
              : (shortcutHint != null && shortcutHint!.isNotEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Center(
                        widthFactor: 1.0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: MidnightVelvetTokens.surfacePrimary,
                            borderRadius: BorderRadius.circular(
                              MidnightVelvetTokens.radiusXs,
                            ),
                            border: Border.all(
                              color: MidnightVelvetTokens.borderSubtle,
                              width: 1.0,
                            ),
                          ),
                          child: Text(
                            shortcutHint!,
                            style: MidnightVelvetTokens.monoBadge.copyWith(
                              color: MidnightVelvetTokens.textMuted,
                            ),
                          ),
                        ),
                      ),
                    )
                  : null),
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
  final bool isError;

  const DesktopStateBox({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.isLoading = false,
    this.isError = false,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = isError
        ? MidnightVelvetTokens.errorContainer
        : MidnightVelvetTokens.surfacePrimary;
    final borderColor = isError
        ? MidnightVelvetTokens.statusError
        : MidnightVelvetTokens.borderSubtle;
    final iconColor = isError
        ? MidnightVelvetTokens.statusError
        : MidnightVelvetTokens.textMuted;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusMd),
        border: Border.all(color: borderColor, width: 1.0),
      ),
      child: Row(
        children: [
          if (isLoading)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.0,
                color: MidnightVelvetTokens.warmChampagne,
              ),
            )
          else if (icon != null)
            Icon(
              icon,
              size: 24,
              color: iconColor,
            ),
          if (isLoading || icon != null) const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: MidnightVelvetTokens.cardTitle.copyWith(
                    color: isError
                        ? MidnightVelvetTokens.statusError
                        : MidnightVelvetTokens.textPrimary,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: MidnightVelvetTokens.bodySmall,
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
                foregroundColor: isError
                    ? MidnightVelvetTokens.statusError
                    : MidnightVelvetTokens.textPrimary,
                backgroundColor: MidnightVelvetTokens.surfaceElevated,
                side: BorderSide(
                  color: isError
                      ? MidnightVelvetTokens.statusError
                      : MidnightVelvetTokens.borderStrong,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                ),
              ),
              child: Text(
                actionLabel!,
                style: MidnightVelvetTokens.bodySmall.copyWith(
                  fontWeight: FontWeight.w600,
                  color: isError
                      ? MidnightVelvetTokens.statusError
                      : MidnightVelvetTokens.textPrimary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Standardized 52px Midnight Velvet desktop track row with active state,
/// source tag (`LOCAL`/`STREAM`), tabular duration, and inline row actions.
class DesktopTrackRow extends StatefulWidget {
  final int? index;
  final MusicItem track;
  final bool isActive;
  final bool isPlaying;
  final bool isLoading;
  final bool isFavorited;
  final String? subtitleOverride;
  final String? albumOverride;
  final String? sourceTag;
  final VoidCallback? onTap;
  final VoidCallback? onFavoriteTap;
  final VoidCallback? onAddToQueueTap;
  final VoidCallback? onMoreTap;

  const DesktopTrackRow({
    super.key,
    this.index,
    required this.track,
    this.isActive = false,
    this.isPlaying = false,
    this.isLoading = false,
    this.isFavorited = false,
    this.subtitleOverride,
    this.albumOverride,
    this.sourceTag,
    this.onTap,
    this.onFavoriteTap,
    this.onAddToQueueTap,
    this.onMoreTap,
  });

  @override
  State<DesktopTrackRow> createState() => _DesktopTrackRowState();
}

class _DesktopTrackRowState extends State<DesktopTrackRow> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = widget.isActive
        ? MidnightVelvetTokens.velvetCrimsonTint
        : _pressed
            ? MidnightVelvetTokens.surfaceActive
            : _hovered
                ? MidnightVelvetTokens.surfaceElevated
                : MidnightVelvetTokens.surfacePrimary;

    final borderColor = _focused
        ? MidnightVelvetTokens.borderFocus
        : widget.isActive
            ? MidnightVelvetTokens.borderStrong
            : _hovered
                ? MidnightVelvetTokens.borderStrong
                : MidnightVelvetTokens.borderSubtle;

    final resolvedTag =
        widget.sourceTag ?? (widget.track.isYoutube ? 'STREAM' : 'LOCAL');
    final isLocalTag = resolvedTag.toUpperCase() == 'LOCAL';
    final isStreamTag = resolvedTag.toUpperCase() == 'STREAM';
    final tagColor = isLocalTag
        ? MidnightVelvetTokens.statusSuccess
        : isStreamTag
            ? MidnightVelvetTokens.warmChampagne
            : MidnightVelvetTokens.textSecondary;

    final resolvedAlbum = widget.albumOverride ?? widget.track.album;
    final resolvedSubtitle = widget.subtitleOverride ?? widget.track.artist;
    final resolvedDuration =
        widget.track.duration.isNotEmpty ? widget.track.duration : '--:--';

    return LayoutBuilder(
      builder: (context, constraints) {
        final showAlbumColumn = constraints.maxWidth >= 560 &&
            resolvedAlbum != null &&
            resolvedAlbum.trim().isNotEmpty;
        final showSourceTag = constraints.maxWidth >= 420;

        return FocusableActionDetector(
          enabled: widget.onTap != null,
          onShowHoverHighlight: (v) => setState(() => _hovered = v),
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          mouseCursor: widget.onTap != null
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap?.call();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.onTap != null
                ? (_) => setState(() => _pressed = true)
                : null,
            onTapCancel: () => setState(() => _pressed = false),
            onTapUp: (_) => setState(() => _pressed = false),
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: Duration(milliseconds: _pressed ? 75 : 110),
              curve: Curves.easeOutCubic,
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius:
                    BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                border: Border.all(
                  color: borderColor,
                  width: _focused ? 2.0 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  if (widget.index != null ||
                      widget.isLoading ||
                      widget.isPlaying ||
                      widget.isActive) ...[
                    SizedBox(
                      width: 28,
                      child: Center(
                        child: widget.isLoading
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.0,
                                  color: MidnightVelvetTokens.warmChampagne,
                                ),
                              )
                            : widget.isPlaying
                                ? const Icon(
                                    Icons.graphic_eq_rounded,
                                    size: 16,
                                    color: MidnightVelvetTokens.warmChampagne,
                                  )
                                : widget.index != null
                                    ? Text(
                                        widget.index!.toString().padLeft(2, '0'),
                                        style: MidnightVelvetTokens.monoTime
                                            .copyWith(
                                          color: widget.isActive
                                              ? MidnightVelvetTokens
                                                  .warmChampagne
                                              : MidnightVelvetTokens.textMuted,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.play_arrow_rounded,
                                        size: 16,
                                        color:
                                            MidnightVelvetTokens.warmChampagne,
                                      ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: MidnightVelvetTokens.artworkFallbackBg,
                      borderRadius:
                          BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                      border: Border.all(
                        color: MidnightVelvetTokens.borderSubtle,
                        width: 1.0,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        MidnightVelvetTokens.radiusSm - 1,
                      ),
                      child: MieeArtworkImage(
                        musicItem: widget.track,
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 4,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.track.displayTitle,
                          style: MidnightVelvetTokens.cardTitle.copyWith(
                            color: widget.isActive
                                ? MidnightVelvetTokens.warmChampagne
                                : MidnightVelvetTokens.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          resolvedSubtitle,
                          style: MidnightVelvetTokens.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (showAlbumColumn) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: Text(
                        resolvedAlbum,
                        style: MidnightVelvetTokens.bodySmall.copyWith(
                          color: MidnightVelvetTokens.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  if (showSourceTag) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: MidnightVelvetTokens.surfaceRecessed,
                        borderRadius: BorderRadius.circular(
                          MidnightVelvetTokens.radiusXs,
                        ),
                        border: Border.all(
                          color: MidnightVelvetTokens.borderSubtle,
                          width: 1.0,
                        ),
                      ),
                      child: Text(
                        resolvedTag,
                        style: MidnightVelvetTokens.monoBadge.copyWith(
                          color: tagColor,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 44,
                    child: Text(
                      resolvedDuration,
                      textAlign: TextAlign.right,
                      style: MidnightVelvetTokens.monoTime,
                    ),
                  ),
                  if (widget.onFavoriteTap != null) ...[
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: widget.onFavoriteTap,
                      tooltip: widget.isFavorited
                          ? 'Remove from Favorites'
                          : 'Add to Favorites',
                      icon: Icon(
                        widget.isFavorited
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 17,
                        color: widget.isFavorited
                            ? MidnightVelvetTokens.velvetCrimson
                            : MidnightVelvetTokens.textMuted,
                      ),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(28, 28),
                      ),
                    ),
                  ],
                  if (widget.onAddToQueueTap != null) ...[
                    const SizedBox(width: 2),
                    IconButton(
                      onPressed: widget.onAddToQueueTap,
                      tooltip: 'Add to Queue',
                      icon: const Icon(
                        Icons.add_to_queue_rounded,
                        size: 17,
                        color: MidnightVelvetTokens.textSecondary,
                      ),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(28, 28),
                      ),
                    ),
                  ],
                  if (widget.onMoreTap != null) ...[
                    const SizedBox(width: 2),
                    IconButton(
                      onPressed: widget.onMoreTap,
                      tooltip: 'More options',
                      icon: const Icon(
                        Icons.more_horiz_rounded,
                        size: 18,
                        color: MidnightVelvetTokens.textSecondary,
                      ),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(28, 28),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Shared Midnight Velvet split-header detail layout for Albums, Playlists,
/// Artists, and secondary detail routes rendered inside [DesktopShell].
class DesktopDetailScaffold extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String? eyebrow;
  final MusicItem? coverItem;
  final String? coverUrl;
  final List<Widget> actions;
  final Widget body;
  final VoidCallback? onBack;

  const DesktopDetailScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.coverItem,
    this.coverUrl,
    this.actions = const [],
    required this.body,
    this.onBack,
  });

  @override
  State<DesktopDetailScaffold> createState() => _DesktopDetailScaffoldState();
}

class _DesktopDetailScaffoldState extends State<DesktopDetailScaffold> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final backAction =
        widget.onBack ?? () => Navigator.of(context).maybePop();

    return ColoredBox(
      color: MidnightVelvetTokens.canvasBase,
      child: Scrollbar(
        controller: _scrollController,
        child: SingleChildScrollView(
          controller: _scrollController,
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: backAction,
                  icon: const Icon(Icons.arrow_back_rounded, size: 16),
                  label: const Text('Back'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: MidnightVelvetTokens.textSecondary,
                    backgroundColor: MidnightVelvetTokens.surfacePrimary,
                    side: const BorderSide(
                      color: MidnightVelvetTokens.borderSubtle,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        MidnightVelvetTokens.radiusSm,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              LayoutBuilder(
                builder: (context, constraints) {
                  final cover = Container(
                    width: 180,
                    height: 180,
                    decoration: BoxDecoration(
                      color: MidnightVelvetTokens.artworkFallbackBg,
                      borderRadius: BorderRadius.circular(
                        MidnightVelvetTokens.radiusMd,
                      ),
                      border: Border.all(
                        color: MidnightVelvetTokens.borderSubtle,
                        width: 1.0,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        MidnightVelvetTokens.radiusMd - 1,
                      ),
                      child: AspectRatio(
                        aspectRatio: 1.0,
                        child: MieeArtworkImage(
                          musicItem: widget.coverItem,
                          explicitUrl: widget.coverUrl,
                          width: 180,
                          height: 180,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  );

                  final metadata = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.eyebrow != null &&
                          widget.eyebrow!.isNotEmpty) ...[
                        Text(
                          widget.eyebrow!.toUpperCase(),
                          style: MidnightVelvetTokens.labelMicro.copyWith(
                            color: MidnightVelvetTokens.warmChampagne,
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Text(
                        widget.title,
                        style: MidnightVelvetTokens.displayHero,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (widget.subtitle != null &&
                          widget.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          widget.subtitle!,
                          style: MidnightVelvetTokens.bodyMedium,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (widget.actions.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: widget.actions,
                        ),
                      ],
                    ],
                  );

                  if (constraints.maxWidth < 560) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        cover,
                        const SizedBox(height: 18),
                        metadata,
                      ],
                    );
                  }

                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      cover,
                      const SizedBox(width: 24),
                      Expanded(child: metadata),
                    ],
                  );
                },
              ),
              const SizedBox(height: 24),
              const Divider(
                height: 1,
                thickness: 1,
                color: MidnightVelvetTokens.borderSubtle,
              ),
              const SizedBox(height: 24),
              widget.body,
            ],
          ),
        ),
      ),
    );
  }
}
