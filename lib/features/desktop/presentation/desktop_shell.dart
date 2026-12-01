import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/midnight_velvet_tokens.dart';
import '../../../core/audio/providers.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../search/providers/search_providers.dart';
import 'views/desktop_crates_view.dart';
import 'views/desktop_dashboard_view.dart';
import 'views/desktop_heavy_rotation_view.dart';
import 'views/desktop_local_library_view.dart';
import 'views/desktop_search_view.dart';
import 'widgets/desktop_floating_player.dart';
import 'widgets/desktop_sidebar.dart';
import 'widgets/session_queue_view.dart';

/// Persistent Midnight Velvet desktop application shell driven by GoRouter URI.
class DesktopShell extends ConsumerStatefulWidget {
  final Widget? child;
  final String? currentPath;

  const DesktopShell({
    super.key,
    this.child,
    this.currentPath,
  });

  @override
  ConsumerState<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends ConsumerState<DesktopShell> {
  bool _isQueuePanelOpen = false;
  int _searchFocusRequest = 0;

  void _goTo(String path, {bool focusSearch = false}) {
    if (focusSearch) {
      setState(() {
        _searchFocusRequest++;
      });
    }
    final router = GoRouter.maybeOf(context);
    if (router != null && widget.currentPath != path) {
      router.go(path);
    }
  }

  void _toggleQueuePanel() {
    setState(() {
      _isQueuePanelOpen = !_isQueuePanelOpen;
    });
  }

  Future<void> _handleDisconnectSession() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: MidnightVelvetTokens.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusLg),
          side: const BorderSide(color: MidnightVelvetTokens.borderStrong),
        ),
        title: Text(
          'Sign Out',
          style: MidnightVelvetTokens.sectionTitle,
        ),
        content: Text(
          'Sign out of this session and return to the login screen?',
          style: MidnightVelvetTokens.bodyMedium,
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: MidnightVelvetTokens.textSecondary,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: MidnightVelvetTokens.velvetCrimson,
              foregroundColor: MidnightVelvetTokens.onAccent,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  MidnightVelvetTokens.radiusSm,
                ),
              ),
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(playerControllerProvider.notifier).stop();
    } catch (_) {}
    try {
      await ref.read(authControllerProvider.notifier).signOut();
    } catch (_) {}
    if (!mounted) return;
    GoRouter.maybeOf(context)?.go('/login');
  }

  void _openSearchWithQuery(String query) {
    ref.read(searchNotifierProvider.notifier).searchNow(query);
    _goTo('/search', focusSearch: true);
  }

  bool _hasEditableFocus() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    if (ctx.findAncestorWidgetOfExactType<EditableText>() != null) {
      return true;
    }
    var hasDescendantEditable = false;
    void visitor(Element element) {
      if (hasDescendantEditable) return;
      if (element.widget is EditableText) {
        hasDescendantEditable = true;
        return;
      }
      element.visitChildren(visitor);
    }
    ctx.visitChildElements(visitor);
    return hasDescendantEditable;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final hardware = HardwareKeyboard.instance;

    if (event is KeyDownEvent &&
        key == LogicalKeyboardKey.keyK &&
        (hardware.isControlPressed || hardware.isMetaPressed)) {
      _goTo('/search', focusSearch: true);
      return KeyEventResult.handled;
    }

    if (event is KeyDownEvent && key == LogicalKeyboardKey.escape) {
      if (_isQueuePanelOpen) {
        setState(() => _isQueuePanelOpen = false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Never intercept Space or Arrow keys while typing in a text field.
    if (_hasEditableFocus()) {
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent && key == LogicalKeyboardKey.space) {
      ref.read(playerControllerProvider.notifier).togglePlayPause();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final state = ref.read(playerControllerProvider);
      if (state.currentTrack == null || state.duration <= Duration.zero) {
        return KeyEventResult.ignored;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        final newPos = state.position - const Duration(seconds: 5);
        final clamped = newPos < Duration.zero ? Duration.zero : newPos;
        ref.read(playerControllerProvider.notifier).seek(clamped);
      } else {
        final newPos = state.position + const Duration(seconds: 5);
        final clamped =
            newPos > state.duration ? state.duration : newPos;
        ref.read(playerControllerProvider.notifier).seek(clamped);
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final effectivePath = widget.currentPath ?? '/';

    return Theme(
      data: MidnightVelvetTokens.darkTheme,
      child: Focus(
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Scaffold(
          backgroundColor: MidnightVelvetTokens.canvasBase,
          body: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final isWideSidebar = width >= 1200;
                    final isDockedQueue = width >= 1080;
                    final railWidth = isWideSidebar
                        ? DesktopSidebar.expandedWidth
                        : (width >= 900
                            ? DesktopSidebar.compactWidth
                            : DesktopSidebar.narrowWidth);
                    final queueWidth = width >= 1200 ? 340.0 : 320.0;
                    final stage = _resolveStageWidget();

                    if (isDockedQueue) {
                      return Row(
                        children: [
                          DesktopSidebar(
                            currentPath: effectivePath,
                            isExpanded: isWideSidebar,
                            railWidth: railWidth,
                            onSearchTap: () =>
                                _goTo('/search', focusSearch: true),
                            onLogout: _handleDisconnectSession,
                          ),
                          Expanded(child: stage),
                          if (_isQueuePanelOpen)
                            SizedBox(
                              width: queueWidth,
                              child: SessionQueueView(
                                onClose: _toggleQueuePanel,
                                isCompact: width < 1200,
                              ),
                            ),
                        ],
                      );
                    }

                    final drawerWidth =
                        math.min(320.0, math.max(240.0, width - railWidth));

                    return Row(
                      children: [
                        DesktopSidebar(
                          currentPath: effectivePath,
                          isExpanded: false,
                          railWidth: railWidth,
                          onSearchTap: () =>
                              _goTo('/search', focusSearch: true),
                          onLogout: _handleDisconnectSession,
                        ),
                        Expanded(
                          child: Stack(
                            children: [
                              Positioned.fill(child: stage),
                              if (_isQueuePanelOpen) ...[
                                Positioned.fill(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: _toggleQueuePanel,
                                    child: const ColoredBox(
                                      color: Color(0x9908070A),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 0,
                                  bottom: 0,
                                  right: 0,
                                  width: drawerWidth,
                                  child: SessionQueueView(
                                    onClose: _toggleQueuePanel,
                                    isCompact: true,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              DesktopFloatingPlayer(
                isQueueOpen: _isQueuePanelOpen,
                currentPath: effectivePath,
                onToggleQueue: _toggleQueuePanel,
                onOpenNowSpinning: () {
                  _goTo(
                    effectivePath == '/now-playing' ? '/home' : '/now-playing',
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _resolveStageWidget() {
    // Support standalone widget tests mounting DesktopShell(child: ...) directly.
    if (widget.currentPath == null && widget.child != null) {
      return widget.child!;
    }

    final path = widget.currentPath ?? '/';
    switch (path) {
      case '/':
      case '/home':
        return _buildDashboardView();
      case '/search':
        return DesktopSearchView(focusRequestVersion: _searchFocusRequest);
      case '/local-songs':
        return const DesktopLocalLibraryView();
      case '/playlists':
        return DesktopCratesView(
          onOpenCatalog: () => _goTo('/local-songs'),
          onSearchQuery: _openSearchWithQuery,
        );
      case '/liked-songs':
        return const DesktopHeavyRotationView();
      default:
        return widget.child ?? _buildDashboardView();
    }
  }

  Widget _buildDashboardView() {
    return DesktopDashboardView(
      onSearchTap: () => _goTo('/search', focusSearch: true),
      onSeeAllContinue: () => _goTo('/history'),
      onSeeAllArtists: () => _goTo('/local-songs'),
      onSeeAllMixes: () => _goTo('/playlists'),
      onProfileTap: () => _goTo('/settings'),
      onArtistTap: (artist) {
        final encodedId = Uri.encodeComponent(artist.id.trim());
        GoRouter.maybeOf(context)?.push('/artist/$encodedId', extra: artist);
      },
    );
  }
}
