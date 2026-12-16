import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/audio/providers.dart';
import '../../../shared/models/music_item.dart';
import '../../../shared/models/track.dart';
import '../../media/domain/models.dart';
import '../../media/providers/media_providers.dart';
import '../../library/providers/library_providers.dart';
import '../domain/playlist_model.dart';
import '../providers/playlist_providers.dart';
import 'widgets/create_playlist_dialog.dart';
import 'widgets/join_playlist_dialog.dart';
import 'widgets/playlist_collaboration_sheet.dart';
import '../../../shared/widgets/widgets.dart';
import '../../wrapped/providers/wrapped_providers.dart';
import '../../artwork/presentation/miee_artwork_image.dart';

/// Recreated "Your Library" screen matching the reference design:
/// - Cocoa Plum sidebar + Vanilla Cream canvas
/// - "Your Library" serif heading with Search and "Recently Added ∨" sort pill
/// - Filter chips: Playlists (selected in Dusty Rose), Artists, Albums, Songs
/// - Grid Cards: Liked Songs (Dusty Rose card with white heart), Chill Vibes, Focus, + Create Playlist
/// - Structured list table: Name, Type, Added, options menu
class PlaylistsPage extends ConsumerStatefulWidget {
  const PlaylistsPage({super.key});

  @override
  ConsumerState<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends ConsumerState<PlaylistsPage> {
  String _selectedFilter = 'Playlists';
  final String _sortOption = 'Recently Added';

  static const List<String> _baseFilters = [
    'Playlists',
    'Artists',
    'Albums',
    'Songs',
  ];

  void _showPlaylistOptions(
      BuildContext context, WidgetRef ref, PlaylistModel playlist) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: context.colors.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24.0)),
      ),
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.75,
          ),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(sheetContext).padding.bottom + 16.0,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Drag handle
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: EdgeInsets.only(top: 12.0, bottom: 8.0),
                      decoration: BoxDecoration(
                        color: context.colors.borderSubtle,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
                    child: Text(
                      playlist.name,
                      style: GoogleFonts.playfairDisplay(
                        fontSize: 18,
                        color: context.colors.textPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Divider(color: context.colors.borderSubtle, height: 1),
                  ListTile(
                    leading:
                        Icon(Icons.group_outlined, color: context.colors.textPrimary),
                    title: Text('Collaboration & Sharing',
                        style: GoogleFonts.geist(color: context.colors.textPrimary)),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      showPlaylistCollaborationSheet(context, playlist);
                    },
                  ),
                  ListTile(
                    leading:
                        Icon(Icons.edit_outlined, color: context.colors.textPrimary),
                    title: Text('Rename Playlist',
                        style: GoogleFonts.geist(color: context.colors.textPrimary)),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      showCreatePlaylistDialog(
                        context,
                        existingId: playlist.id,
                        initialName: playlist.name,
                      );
                    },
                  ),
                  ListTile(
                    leading:
                        Icon(Icons.copy_outlined, color: context.colors.textPrimary),
                    title: Text('Duplicate Playlist',
                        style: GoogleFonts.geist(color: context.colors.textPrimary)),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      ref
                          .read(playlistControllerProvider.notifier)
                          .duplicatePlaylist(playlist.id);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Duplicated "${playlist.name}"'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                  ),
                  ListTile(
                    leading:
                        Icon(Icons.image_outlined, color: context.colors.textPrimary),
                    title: Text('Change Cover',
                        style: GoogleFonts.geist(color: context.colors.textPrimary)),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _pickPlaylistCover(context, ref, playlist.id);
                    },
                  ),
                  if (playlist.customCoverPath != null)
                    ListTile(
                      leading: Icon(Icons.hide_image_outlined,
                          color: context.colors.textSecondary),
                      title: Text('Remove Custom Cover',
                          style: GoogleFonts.geist(color: context.colors.textSecondary)),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        ref
                            .read(playlistControllerProvider.notifier)
                            .updateCoverPath(playlist.id, null);
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.delete_outline, color: Colors.red),
                    title: Text('Delete Playlist',
                        style: GoogleFonts.geist(color: Colors.red)),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _confirmDelete(context, ref, playlist);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickPlaylistCover(
      BuildContext context, WidgetRef ref, String playlistId) async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
    );
    if (picked == null) return;
    await ref
        .read(playlistControllerProvider.notifier)
        .updateCoverPath(playlistId, picked.path);
  }

  void _confirmDelete(
      BuildContext context, WidgetRef ref, PlaylistModel playlist) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E1F24) : context.colors.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: isDark ? Colors.white12 : context.colors.borderSubtle),
        ),
        title: Text(
          'Delete Playlist',
          style: GoogleFonts.playfairDisplay(
            fontWeight: FontWeight.bold,
            color: isDark ? const Color(0xFFF6F6F4) : context.colors.textPrimary,
          ),
        ),
        content: Text(
          'Are you sure you want to delete "${playlist.name}"? This action cannot be undone.',
          style: GoogleFonts.geist(
            color: isDark ? const Color(0xFFA1A1AA) : context.colors.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: Text(
              'Cancel',
              style: GoogleFonts.geist(
                color: isDark ? const Color(0xFFA1A1AA) : context.colors.textSecondary,
              ),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.error,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () {
              ref
                  .read(playlistControllerProvider.notifier)
                  .deletePlaylist(playlist.id);
              Navigator.of(dialogCtx).pop();
            },
            child: Text(
              'Delete',
              style: GoogleFonts.geist(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSortDropdown() {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: context.colors.surfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.colors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _sortOption,
            style: GoogleFonts.geist(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: context.colors.textPrimary,
            ),
          ),
          SizedBox(width: 4),
          Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 18,
            color: context.colors.textPrimary,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(allPlaylistsProvider);
    final favorites = ref.watch(favoritesProvider);
    final localSongs = ref.watch(songsProvider);
    final localArtists = ref.watch(artistsProvider);
    final localAlbums = ref.watch(albumsProvider);
    final isWrappedEligible = ref.watch(wrappedEligibilityProvider).isEligible;
    final activeFilters = [
      ..._baseFilters,
      if (isWrappedEligible) '✨ Wrapped',
    ];

    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 960;

    return Scaffold(
      backgroundColor: context.colors.backgroundPrimary,
      appBar: isDesktop
          ? null
          : MieeBrandHeader(
              title: 'Library',
              actions: [
                IconButton(
                  icon: Icon(
                    Icons.group_add_outlined,
                    color: context.colors.textPrimary,
                    size: 24,
                  ),
                  splashRadius: 20,
                  tooltip: 'Join Collaborative Playlist',
                  onPressed: () => showJoinPlaylistDialog(context),
                ),
                IconButton(
                  icon: Icon(
                    Icons.add_rounded,
                    color: context.colors.textPrimary,
                    size: 26,
                  ),
                  splashRadius: 20,
                  tooltip: 'Create Playlist',
                  onPressed: () => showCreatePlaylistDialog(context),
                ),
                IconButton(
                  icon: Icon(
                    Icons.settings_outlined,
                    color: context.colors.textPrimary,
                    size: 22,
                  ),
                  splashRadius: 20,
                  tooltip: 'Settings',
                  onPressed: () => context.push('/settings'),
                ),
                const SizedBox(width: 8),
              ],
            ),
      body: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: isDesktop ? 28.0 : AppSpacing.marginMobile,
          vertical: 12.0,
        ),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isDesktop) ...[
              // ── MOBILE: REFERENCE SCREEN 3 CATEGORIES LIST ──
              _buildCategoryTile(
                icon: Icons.favorite_border_rounded,
                title: 'Liked Songs',
                subtitle: '${favorites.length} songs',
                onTap: () => context.push('/liked-songs'),
              ),
              const SizedBox(height: 10),
              _buildCategoryTile(
                icon: Icons.file_download_outlined,
                title: 'Downloads',
                subtitle: '${localSongs.length} songs',
                onTap: () => context.push('/local-songs'),
              ),
              const SizedBox(height: 10),
              _buildCategoryTile(
                icon: Icons.queue_music_rounded,
                title: 'Playlists',
                subtitle: '${playlists.length} playlists',
                onTap: () {
                  setState(() => _selectedFilter = 'Playlists');
                },
              ),
              const SizedBox(height: 10),
              _buildCategoryTile(
                icon: Icons.album_outlined,
                title: 'Albums',
                subtitle: '${localAlbums.length} albums',
                onTap: () {
                  setState(() => _selectedFilter = 'Albums');
                },
              ),
              const SizedBox(height: 10),
              _buildCategoryTile(
                icon: Icons.person_outline_rounded,
                title: 'Artists',
                subtitle: '${localArtists.length} artists',
                onTap: () {
                  setState(() => _selectedFilter = 'Artists');
                },
              ),

              const SizedBox(height: 28),

              // ── RECENTLY ADDED SECTION ──
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Recently Added',
                      style: GoogleFonts.geist(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: context.colors.textPrimary,
                        letterSpacing: -0.3,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () {
                      setState(() => _selectedFilter = 'Playlists');
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'See All',
                          style: GoogleFonts.geist(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: context.colors.textSecondary,
                          ),
                        ),
                        SizedBox(width: 2),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: context.colors.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Horizontal row of recently added square artwork cards
              _buildRecentlyAddedRow(context, playlists, localAlbums),

              const SizedBox(height: 32),
            ],

            // ── Top Controls Row ──
            if (isDesktop)
              Row(
                children: [
                  Text(
                    'Your Library',
                    style: GoogleFonts.playfairDisplay(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: context.colors.textPrimary,
                    ),
                  ),
                  const Spacer(),

                  // Search Icon Button
                  IconButton(
                    icon: Icon(
                      Icons.search_rounded,
                      color: context.colors.textPrimary,
                      size: 22,
                    ),
                    onPressed: () => context.go('/search'),
                  ),

                  const SizedBox(width: 8),

                  // "Recently Added ∨" Dropdown Pill
                  _buildSortDropdown(),
                ],
              )
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '${playlists.length} playlists',
                      style: GoogleFonts.geist(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: context.colors.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildSortDropdown(),
                ],
              ),
            const SizedBox(height: 16),

            // ── Filter Pills: Playlists, Artists, Albums, Songs ──
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: activeFilters.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final f = activeFilters[index];
                  final isWrappedPill = f.contains('Wrapped');
                  final isSelected = _selectedFilter == f;

                  return InkWell(
                    onTap: () {
                      if (isWrappedPill) {
                        context.push('/wrapped');
                        return;
                      }
                      setState(() => _selectedFilter = f);
                    },
                    borderRadius: BorderRadius.circular(17),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: isWrappedPill
                            ? context.colors.textPrimary
                            : (isSelected ? context.colors.accentTint : context.colors.surfaceCard),
                        borderRadius: BorderRadius.circular(17),
                        border: Border.all(
                          color: isWrappedPill
                              ? context.colors.accentTint
                              : (isSelected ? context.colors.accentTint : context.colors.borderSubtle),
                          width: 1.0,
                        ),
                      ),
                      child: Text(
                        f,
                        style: GoogleFonts.geist(
                          fontSize: 13,
                          fontWeight:
                              (isSelected || isWrappedPill) ? FontWeight.w700 : FontWeight.w500,
                          color: (isSelected || isWrappedPill)
                              ? context.colors.surfaceCard
                              : context.colors.textPrimary,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 24),

            // ── Grid Cards: Liked Songs, User Playlists, + Create Playlist ──
            _buildGridCardsRow(context, playlists, favorites),

            const SizedBox(height: 32),

            // ── Structured Table: Name, Type, Added, Options ──
            _buildStructuredTable(
              context,
              playlists,
              localSongs,
              localArtists,
              localAlbums,
              favorites,
            ),

            const SizedBox(height: 100),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: context.colors.surfaceInput,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                color: context.colors.accentCobalt,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.geist(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: context.colors.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: GoogleFonts.geist(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: context.colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: context.colors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentlyAddedRow(
    BuildContext context,
    List<PlaylistModel> playlists,
    List<MediaAlbum> localAlbums,
  ) {
    final items = <({String title, String? image, VoidCallback onTap})>[];

    for (final p in playlists.take(4)) {
      items.add((
        title: p.name,
        image: p.effectiveCoverUrl,
        onTap: () => context.push('/playlist/${p.id}'),
      ));
    }

    if (items.length < 4) {
      for (final a in localAlbums.take(4 - items.length)) {
        items.add((
          title: a.title,
          image: a.artworkPath,
          onTap: () => context.push('/album/${a.id}', extra: a),
        ));
      }
    }

    // Fallback items if library is empty
    if (items.isEmpty) {
      items.addAll([
        (
          title: 'Deep House',
          image: 'assets/images/banner_discover.png',
          onTap: () => context.push('/liked-songs'),
        ),
        (
          title: 'Nordic Echoes',
          image: 'assets/images/banner_your_music.png',
          onTap: () => context.push('/liked-songs'),
        ),
        (
          title: 'Blue Horizon',
          image: 'assets/images/banner_listen_together.png',
          onTap: () => context.push('/liked-songs'),
        ),
      ]);
    }

    return SizedBox(
      height: 104,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final item = items[index];
          return GestureDetector(
            onTap: item.onTap,
            child: Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: context.colors.surfaceInput,
                boxShadow: [
                  BoxShadow(
                    color: context.colors.textPrimary.withValues(alpha: 0.04),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildSafeImage(
                      rawPath: item.image,
                      width: null,
                      height: null,
                      fit: BoxFit.cover,
                      fallback: Center(
                        child: Icon(Icons.album_rounded,
                            color: context.colors.textSecondary, size: 32),
                      ),
                    ),
                    // Gradient overlay with title
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.5),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 8,
                      left: 8,
                      right: 8,
                      child: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.geist(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ── GRID CARDS ROW ─────────────────────────────────────────────────────────

  Widget _buildGridCardsRow(
    BuildContext context,
    List<PlaylistModel> playlists,
    List<Track> favorites,
  ) {
    return SizedBox(
      height: 180,
      child: ListView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        children: [
          // 1. Liked Songs Card (Solid Dusty Rose with white heart)
          InkWell(
            onTap: () => context.push('/liked-songs'),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 146,
              height: 180,
              padding: EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: context.colors.accentTint,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: context.colors.accentTint.withOpacity(0.3),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Center(
                    child: Padding(
                      padding: EdgeInsets.only(top: 24),
                      child: Icon(
                        Icons.favorite_rounded,
                        size: 44,
                        color: context.colors.surfaceCard,
                      ),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Liked Songs',
                        style: GoogleFonts.geist(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: context.colors.surfaceCard,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        '${favorites.length} songs',
                        style: GoogleFonts.geist(
                          fontSize: 11.5,
                          color: context.colors.surfaceCard.withOpacity(0.8),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),

          // Real User Playlists
          for (final playlist in playlists) ...[
            _buildCoverCard(
              title: playlist.name,
              subtitle: '${playlist.songCount} songs',
              imageUrl: playlist.effectiveCoverUrl,
              fallbackTrack: playlist.tracks.isNotEmpty ? playlist.tracks.first : null,
              onTap: () => context.push('/playlist/${playlist.id}'),
            ),
            const SizedBox(width: 14),
          ],

          // "+ Create Playlist" Card
          InkWell(
            onTap: () => showCreatePlaylistDialog(context),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 146,
              height: 180,
              decoration: BoxDecoration(
                color: context.colors.surfaceCard.withOpacity(0.6),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: context.colors.borderSubtle,
                  width: 1.5,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: context.colors.surfaceInput.withOpacity(0.4),
                    ),
                    child: Icon(
                      Icons.add_rounded,
                      size: 26,
                      color: context.colors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Create Playlist',
                    style: GoogleFonts.geist(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.colors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCoverCard({
    required String title,
    required String subtitle,
    String? imageUrl,
    MusicItem? fallbackTrack,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 146,
        height: 180,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.colors.borderSubtle),
          color: context.colors.surfaceInput.withOpacity(0.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            MieeArtworkImage(
              explicitUrl: imageUrl,
              musicItem: fallbackTrack,
              fit: BoxFit.cover,
              width: 146,
              height: 180,
              borderRadius: BorderRadius.circular(16),
              errorWidget: _buildFallbackCover(),
            ),
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    context.colors.textPrimary.withOpacity(0.85),
                  ],
                  stops: const [0.4, 1.0],
                ),
              ),
              padding: const EdgeInsets.all(12),
              alignment: Alignment.bottomLeft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.geist(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: context.colors.surfaceCard,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.geist(
                      fontSize: 11,
                      color: context.colors.surfaceInput,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  
  Widget _buildSafeImage({
    required String? rawPath,
    required double? width,
    required double? height,
    required BoxFit fit,
    required Widget fallback,
    int? cacheWidth,
    int? cacheHeight,
  }) {
    if (rawPath == null || rawPath.trim().isEmpty) return fallback;
    final clean = rawPath.trim();
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      return MieeArtworkImage(
        explicitUrl: clean,
        width: width,
        height: height,
        fit: fit,
        borderRadius: BorderRadius.zero,
        errorWidget: fallback,
      );
    }
    if (clean.startsWith('assets/')) {
      return Image.asset(
        clean,
        width: width,
        height: height,
        fit: fit,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
        errorBuilder: (_, __, ___) => fallback,
      );
    }
    try {
      final normalized = clean.startsWith('file://')
          ? (Uri.tryParse(clean)?.toFilePath() ?? clean.replaceFirst('file://', ''))
          : clean;
      return Image.file(
        File(normalized),
        width: width,
        height: height,
        fit: fit,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
        errorBuilder: (_, __, ___) => fallback,
      );
    } catch (_) {
      return fallback;
    }
  }

  Widget _buildFallbackCover() {
    return Container(
      color: context.colors.textPrimary,
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: 40,
        color: context.colors.surfaceInput,
      ),
    );
  }

  // ── STRUCTURED TABLE (Name, Type, Added) ───────────────────────────────────

  Widget _buildStructuredTable(
    BuildContext context,
    List<PlaylistModel> playlists,
    List<MediaSong> songs,
    List<MediaArtist> artists,
    List<MediaAlbum> albums,
    List<Track> favorites,
  ) {
    final List<Map<String, dynamic>> rows = [];

    if (_selectedFilter == 'Playlists') {
      rows.add({
        'title': 'Liked Songs',
        'type': 'Playlist',
        'added': '${favorites.length} songs',
        'image': null,
        'item': null,
        'isLikedSongs': true,
      });
      for (final p in playlists) {
        rows.add({
          'title': p.name,
          'type': 'Playlist',
          'added': '${p.songCount} songs',
          'image': p.effectiveCoverUrl,
          'item': p,
          'isLikedSongs': false,
        });
      }
    } else if (_selectedFilter == 'Artists') {
      for (final a in artists) {
        rows.add({
          'title': a.name,
          'type': 'Artist',
          'added': '${a.trackCount} songs',
          'image': a.artworkPath,
          'item': a,
          'isLikedSongs': false,
        });
      }
    } else if (_selectedFilter == 'Albums') {
      for (final al in albums) {
        rows.add({
          'title': al.title,
          'type': 'Album',
          'added': '${al.trackCount} tracks',
          'image': al.artworkPath,
          'item': al,
          'isLikedSongs': false,
        });
      }
    } else if (_selectedFilter == 'Songs') {
      for (final s in songs) {
        rows.add({
          'title': s.title,
          'type': 'Song',
          'added': s.artist,
          'image': s.artworkPath,
          'item': s,
          'isLikedSongs': false,
        });
      }
      if (rows.isEmpty) {
        for (final f in favorites) {
          rows.add({
            'title': f.title,
            'type': 'Song',
            'added': f.artist,
            'image': f.imageUrl,
            'item': f,
            'isLikedSongs': false,
          });
        }
      }
    }

    if (rows.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
        alignment: Alignment.center,
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: context.colors.surfaceInput.withOpacity(0.3),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.library_music_rounded,
                color: context.colors.textPrimary,
                size: 28,
              ),
            ),
            SizedBox(height: 16),
            Text(
              'No ${_selectedFilter.toLowerCase()} found',
              style: GoogleFonts.playfairDisplay(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: context.colors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _selectedFilter == 'Playlists'
                  ? 'Create your first playlist using the card above.'
                  : 'Explore search or home to discover music for your library.',
              textAlign: TextAlign.center,
              style: GoogleFonts.geist(
                fontSize: 13,
                color: context.colors.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        // Table Headers
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: Text(
                  'Name',
                  style: GoogleFonts.geist(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.colors.textSecondary,
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  'Type',
                  style: GoogleFonts.geist(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.colors.textSecondary,
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  'Added',
                  style: GoogleFonts.geist(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.colors.textSecondary,
                  ),
                ),
              ),
              SizedBox(width: 32),
            ],
          ),
        ),
        Divider(color: context.colors.borderSubtle, height: 1),

        // Rows
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: rows.length,
          separatorBuilder: (_, __) =>
              Divider(color: context.colors.borderSubtle, height: 1),
          itemBuilder: (context, index) {
            final row = rows[index];
            final title = row['title'] as String;
            final type = row['type'] as String;
            final added = row['added'] as String;
            final img = row['image'] as String?;
            final item = row['item'];
            final isLikedSongs = row['isLikedSongs'] as bool? ?? false;

            return InkWell(
              onTap: () {
                if (isLikedSongs) {
                  context.push('/liked-songs');
                } else if (item is PlaylistModel) {
                  context.push('/playlist/${item.id}');
                } else if (item is MediaSong) {
                  ref
                      .read(playerControllerProvider.notifier)
                      .selectTrack(item, songs, playingFrom: 'Your Library');
                } else if (item is Track) {
                  ref
                      .read(playerControllerProvider.notifier)
                      .selectTrack(item, favorites, playingFrom: 'Liked Songs');
                } else if (item is MediaArtist) {
                  if (item.id.trim().isNotEmpty) {
                    context.push(
                      '/artist/${Uri.encodeComponent(item.id.trim())}',
                      extra: item,
                    );
                  }
                } else if (item is MediaAlbum) {
                  if (item.id.trim().isNotEmpty) {
                    context.push(
                      '/album/${Uri.encodeComponent(item.id.trim())}',
                    );
                  }
                }
              },
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    // Artwork Thumbnail + Name
                    Expanded(
                      flex: 5,
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: isLikedSongs
                                ? Container(
                                    width: 36,
                                    height: 36,
                                    color: context.colors.accentTint,
                                    child: Icon(
                                      Icons.favorite_rounded,
                                      size: 18,
                                      color: context.colors.surfaceCard,
                                    ),
                                  )
                                : _buildSafeImage(
                                    rawPath: img,
                                    width: 36,
                                    height: 36,
                                    fit: BoxFit.cover,
                                    cacheWidth: 72,
                                    cacheHeight: 72,
                                    fallback: Container(
                                      width: 36,
                                      height: 36,
                                      color: context.colors.surfaceInput,
                                      child: Icon(
                                        Icons.music_note_rounded,
                                        size: 18,
                                        color: context.colors.textPrimary,
                                      ),
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.geist(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: context.colors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Type
                    Expanded(
                      flex: 3,
                      child: Text(
                        type,
                        style: GoogleFonts.geist(
                          fontSize: 12.5,
                          color: context.colors.textSecondary,
                        ),
                      ),
                    ),

                    // Added
                    Expanded(
                      flex: 3,
                      child: Text(
                        added,
                        style: GoogleFonts.geist(
                          fontSize: 12.5,
                          color: context.colors.textSecondary,
                        ),
                      ),
                    ),

                    // Three dots options
                    if (item is PlaylistModel)
                      IconButton(
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 18,
                          color: context.colors.textSecondary,
                        ),
                        onPressed: () {
                          _showPlaylistOptions(context, ref, item);
                        },
                      )
                    else
                      const SizedBox(width: 40),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
