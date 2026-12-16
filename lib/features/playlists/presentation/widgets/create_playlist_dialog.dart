import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_radius.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../library/providers/library_providers.dart';
import '../../domain/playlist_model.dart';
import '../../providers/playlist_providers.dart';

/// Shows a dialog to create or rename a playlist.
///
/// [existingId] — when provided, operates in "Edit Playlist" (rename + cover) mode.
/// Returns the playlist id on success, or null if cancelled.
Future<String?> showCreatePlaylistDialog(
  BuildContext context, {
  String? existingId,
  String? initialName,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _CreatePlaylistDialog(
      existingId: existingId,
      initialName: initialName,
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────

class _CreatePlaylistDialog extends ConsumerStatefulWidget {
  final String? existingId;
  final String? initialName;

  const _CreatePlaylistDialog({this.existingId, this.initialName});

  @override
  ConsumerState<_CreatePlaylistDialog> createState() =>
      _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends ConsumerState<_CreatePlaylistDialog> {
  late final TextEditingController _controller;
  String? _error;

  /// Newly picked cover path from gallery (null = nothing picked this session).
  String? _pickedCoverPath;

  /// True when the user explicitly tapped ✕ to remove the cover this session.
  bool _coverCleared = false;

  bool get _isRename => widget.existingId != null;

  /// Fetch the existing [PlaylistModel] when in rename/edit mode.
  PlaylistModel? get _existingPlaylist {
    if (widget.existingId == null) return null;
    final playlists = ref.read(playlistControllerProvider).playlists;
    try {
      return playlists.firstWhere((p) => p.id == widget.existingId);
    } catch (_) {
      return null;
    }
  }

  /// The URL/path that should be rendered in the cover preview right now.
  /// Priority: newly picked → existing persistent cover → nothing (placeholder).
  String? get _displayCoverUrl {
    if (_pickedCoverPath != null) return _pickedCoverPath;
    if (_coverCleared) return null;
    return _existingPlaylist?.effectiveCoverUrl;
  }

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName ?? '');
    _controller.addListener(_validate);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // ── Validation ────────────────────────────────────────────────────────────

  void _validate() {
    final error = ref.read(playlistControllerProvider.notifier).validateName(
          _controller.text,
          excludeId: widget.existingId,
        );
    if (error != _error) setState(() => _error = error);
  }

  // ── Cover actions ─────────────────────────────────────────────────────────

  Future<void> _pickCover() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
    );
    if (picked != null) {
      String finalPath = picked.path;
      try {
        final docsDir = await getApplicationDocumentsDirectory();
        final coversDir = Directory('${docsDir.path}/playlist_covers');
        if (!await coversDir.exists()) {
          await coversDir.create(recursive: true);
        }
        final ext = picked.path.contains('.') ? picked.path.split('.').last : 'jpg';
        final dest = '${coversDir.path}/cover_temp_${DateTime.now().millisecondsSinceEpoch}.$ext';
        await File(picked.path).copy(dest);
        finalPath = dest;
      } catch (_) {}

      setState(() {
        _pickedCoverPath = finalPath;
        _coverCleared = false;
      });
    }
  }

  void _clearCover() => setState(() {
        _pickedCoverPath = null;
        _coverCleared = true;
      });

  // ── Submit ────────────────────────────────────────────────────────────────

  Future<void> _submit() async {
    final name = _controller.text.trim();
    final ctrl = ref.read(playlistControllerProvider.notifier);

    if (_isRename) {
      // 1. Rename
      final err = await ctrl.renamePlaylist(widget.existingId!, name);
      if (err != null) {
        setState(() => _error = err);
        return;
      }
      // 2. Apply cover change (if any)
      if (_pickedCoverPath != null) {
        await ctrl.updateCoverPath(widget.existingId!, _pickedCoverPath);
      } else if (_coverCleared) {
        await ctrl.updateCoverPath(widget.existingId!, null);
      }
      ref.invalidate(userPlaylistsProvider);
      if (mounted) Navigator.of(context).pop(widget.existingId);
    } else {
      // 1. Create playlist
      final id = await ctrl.createPlaylist(name);
      if (id == null) {
        setState(() => _error = ref.read(playlistErrorProvider));
        return;
      }
      // 2. Apply cover immediately if one was picked during creation
      if (_pickedCoverPath != null) {
        await ctrl.updateCoverPath(id, _pickedCoverPath);
      }
      ref.invalidate(userPlaylistsProvider);
      if (mounted) Navigator.of(context).pop(id);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canSubmit = _error == null && _controller.text.trim().isNotEmpty;
    final hasCover = _displayCoverUrl != null;

    if (isDark) {
      return AlertDialog(
        backgroundColor: MidnightVelvetTokens.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusLg),
          side: const BorderSide(color: MidnightVelvetTokens.borderStrong),
        ),
        title: Text(
          _isRename ? 'Edit Playlist' : 'New Playlist',
          style: MidnightVelvetTokens.sectionTitle.copyWith(
            fontSize: 18,
            color: MidnightVelvetTokens.textPrimary,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  GestureDetector(
                    onTap: _pickCover,
                    child: Container(
                      width: 110.0,
                      height: 110.0,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          MidnightVelvetTokens.radiusMd,
                        ),
                        border: Border.all(
                          color: MidnightVelvetTokens.borderStrong,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: hasCover
                          ? _buildCoverPreview(true)
                          : _buildCoverPlaceholder(true),
                    ),
                  ),
                  if (hasCover)
                    Positioned(
                      top: -7.0,
                      right: -7.0,
                      child: GestureDetector(
                        onTap: _clearCover,
                        child: Container(
                          width: 22.0,
                          height: 22.0,
                          decoration: const BoxDecoration(
                            color: MidnightVelvetTokens.statusError,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close,
                            color: MidnightVelvetTokens.onAccent,
                            size: 13.0,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8.0),
            Center(
              child: Text(
                hasCover
                    ? 'Tap to change  ·  ✕ to remove'
                    : 'Tap to add a cover photo',
                style: MidnightVelvetTokens.bodySmall.copyWith(
                  color: MidnightVelvetTokens.textSecondary,
                ),
              ),
            ),
            const SizedBox(height: 16.0),
            TextField(
              controller: _controller,
              autofocus: true,
              maxLength: 100,
              style: MidnightVelvetTokens.bodyMedium.copyWith(
                color: MidnightVelvetTokens.textPrimary,
              ),
              cursorColor: MidnightVelvetTokens.warmChampagne,
              decoration: InputDecoration(
                hintText: 'Playlist name',
                hintStyle: MidnightVelvetTokens.bodyMedium.copyWith(
                  color: MidnightVelvetTokens.textMuted,
                ),
                errorText: _error,
                errorStyle: MidnightVelvetTokens.bodySmall.copyWith(
                  color: MidnightVelvetTokens.statusError,
                ),
                counterText: '',
                filled: true,
                fillColor: MidnightVelvetTokens.surfaceRecessed,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    MidnightVelvetTokens.radiusMd,
                  ),
                  borderSide: const BorderSide(
                    color: MidnightVelvetTokens.borderSubtle,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    MidnightVelvetTokens.radiusMd,
                  ),
                  borderSide: const BorderSide(
                    color: MidnightVelvetTokens.borderFocus,
                    width: 2.0,
                  ),
                ),
                errorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    MidnightVelvetTokens.radiusMd,
                  ),
                  borderSide: const BorderSide(
                    color: MidnightVelvetTokens.statusError,
                  ),
                ),
                focusedErrorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    MidnightVelvetTokens.radiusMd,
                  ),
                  borderSide: const BorderSide(
                    color: MidnightVelvetTokens.statusError,
                    width: 2.0,
                  ),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 12.0,
                ),
              ),
              onSubmitted: (_) => canSubmit ? _submit() : null,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: Text(
              'Cancel',
              style: MidnightVelvetTokens.bodyMedium.copyWith(
                color: MidnightVelvetTokens.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          FilledButton(
            onPressed: canSubmit ? _submit : null,
            style: FilledButton.styleFrom(
              backgroundColor: MidnightVelvetTokens.velvetCrimson,
              foregroundColor: MidnightVelvetTokens.onAccent,
              disabledBackgroundColor: MidnightVelvetTokens.surfaceActive,
              disabledForegroundColor: MidnightVelvetTokens.textDisabled,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  MidnightVelvetTokens.radiusSm,
                ),
              ),
            ),
            child: Text(
              _isRename ? 'Save' : 'Create',
              style: MidnightVelvetTokens.bodyMedium.copyWith(
                color: canSubmit
                    ? MidnightVelvetTokens.onAccent
                    : MidnightVelvetTokens.textDisabled,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      );
    }

    return AlertDialog(
      backgroundColor: context.colors.surfaceCard,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.radiusXl),
      title: Text(
        _isRename ? 'Edit Playlist' : 'New Playlist',
        style: AppTypography.headlineMedium.copyWith(color: context.colors.textPrimary),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Cover picker ──────────────────────────────────────────────────
          Center(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Main tappable square
                GestureDetector(
                  onTap: _pickCover,
                  child: Container(
                    width: 110.0,
                    height: 110.0,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14.0),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22),
                          blurRadius: 10.0,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: hasCover
                        ? _buildCoverPreview(false)
                        : _buildCoverPlaceholder(false),
                  ),
                ),

                // ✕ clear-badge (visible only when a cover is set)
                if (hasCover)
                  Positioned(
                    top: -7.0,
                    right: -7.0,
                    child: GestureDetector(
                      onTap: _clearCover,
                      child: Container(
                        width: 22.0,
                        height: 22.0,
                        decoration: const BoxDecoration(
                          color: Colors.red,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          color: Colors.white,
                          size: 13.0,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          SizedBox(height: 6.0),

          // Hint label below cover picker
          Center(
            child: Text(
              hasCover ? 'Tap to change  ·  ✕ to remove' : 'Tap to add a cover photo',
              style: AppTypography.labelSmall.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ),

          SizedBox(height: 16.0),

          // ── Name field ────────────────────────────────────────────────────
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: 100,
            style: AppTypography.bodyMedium.copyWith(color: context.colors.textPrimary),
            decoration: InputDecoration(
              hintText: 'Playlist name',
              hintStyle: AppTypography.bodyMedium
                  .copyWith(color: context.colors.textSecondary),
              errorText: _error,
              counterText: '',
              filled: true,
              fillColor: context.colors.surfaceInput,
              border: OutlineInputBorder(
                borderRadius: AppRadius.radiusMd,
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 12.0,
              ),
            ),
            onSubmitted: (_) => canSubmit ? _submit() : null,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(
            'Cancel',
            style: AppTypography.labelMedium
                .copyWith(color: context.colors.textSecondary),
          ),
        ),
        FilledButton(
          onPressed: canSubmit ? _submit : null,
          style: FilledButton.styleFrom(
            backgroundColor: context.colors.accentCobalt,
            shape: RoundedRectangleBorder(borderRadius: AppRadius.radiusMd),
          ),
          child: Text(
            _isRename ? 'Save' : 'Create',
            style: AppTypography.labelMedium.copyWith(color: Colors.white),
          ),
        ),
      ],
    );
  }

  // ── Cover helper builders ─────────────────────────────────────────────────

  /// Renders the chosen image with a semi-transparent edit overlay.
  Widget _buildCoverPreview(bool isDark) {
    final url = _displayCoverUrl!;
    final isNetwork = url.startsWith('http');
    final localPath = isNetwork
        ? url
        : (url.startsWith('file://') ? Uri.parse(url).toFilePath() : url);

    return Stack(
      fit: StackFit.expand,
      children: [
        isNetwork
            ? Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth: 220,
                cacheHeight: 220,
                errorBuilder: (_, __, ___) => _buildCoverPlaceholder(isDark),
              )
            : Image.file(
                File(localPath),
                fit: BoxFit.cover,
                cacheWidth: 220,
                cacheHeight: 220,
                errorBuilder: (_, __, ___) => _buildCoverPlaceholder(isDark),
              ),
        // Dim overlay so the edit icon is readable
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.28),
            ),
          ),
        ),
        Center(
          child: Icon(
            Icons.edit_outlined,
            color: isDark ? MidnightVelvetTokens.textPrimary : Colors.white,
            size: 26.0,
          ),
        ),
      ],
    );
  }

  /// Placeholder shown when no cover is set.
  Widget _buildCoverPlaceholder(bool isDark) {
    if (isDark) {
      return Container(
        color: MidnightVelvetTokens.artworkFallbackBg,
        child: const Center(
          child: Icon(
            Icons.add_photo_alternate_outlined,
            color: MidnightVelvetTokens.textMuted,
            size: 36.0,
          ),
        ),
      );
    }

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF111111), Color(0xFF2A2A2A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: const Center(
        child: Icon(
          Icons.add_photo_alternate_outlined,
          color: Colors.white54,
          size: 36.0,
        ),
      ),
    );
  }
}
