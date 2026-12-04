import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/player_controller.dart';
import '../../../../core/audio/providers.dart';
import '../../../../features/library/providers/library_providers.dart';
import '../../../../features/media/domain/models.dart';
import '../../../../features/media/providers/media_providers.dart';
import '../../../../shared/models/track.dart';
import '../widgets/desktop_components.dart';

enum CatalogTab {
  tracks,
  albums,
  artists,
  folders,
}

class DesktopLocalLibraryView extends ConsumerStatefulWidget {
  const DesktopLocalLibraryView({super.key});

  @override
  ConsumerState<DesktopLocalLibraryView> createState() =>
      _DesktopLocalLibraryViewState();
}

class _DesktopLocalLibraryViewState
    extends ConsumerState<DesktopLocalLibraryView> {
  CatalogTab _activeTab = CatalogTab.tracks;
  final TextEditingController _filterController = TextEditingController();
  final FocusNode _filterFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  String _filterQuery = '';

  @override
  void initState() {
    super.initState();
    _filterController.addListener(() {
      setState(() {
        _filterQuery = _filterController.text.trim().toLowerCase();
      });
    });
  }

  @override
  void dispose() {
    _filterController.dispose();
    _filterFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Track _toTrack(MediaSong song) {
    return Track(
      id: song.id,
      title: song.title,
      artist: song.artist,
      imageUrl: song.artworkPath,
      duration: song.duration,
      filePath: song.filePath,
      albumName: song.album.isNotEmpty ? song.album : null,
      sourceProvider: 'local',
      embeddedArtworkPath:
          song.artworkPath.isNotEmpty ? song.artworkPath : null,
    );
  }

  void _showAddFolderDialog(BuildContext context) {
    final folderController = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: MidnightVelvetTokens.surfaceElevated,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusLg),
            side: const BorderSide(color: MidnightVelvetTokens.borderStrong),
          ),
          title: Text(
            'Add Music Folder',
            style: MidnightVelvetTokens.sectionTitle,
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enter the absolute path to a folder containing audio files on this machine:',
                  style: MidnightVelvetTokens.bodyMedium,
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: MidnightVelvetTokens.surfaceRecessed,
                    borderRadius:
                        BorderRadius.circular(MidnightVelvetTokens.radiusMd),
                    border:
                        Border.all(color: MidnightVelvetTokens.borderSubtle),
                  ),
                  child: TextField(
                    controller: folderController,
                    cursorColor: MidnightVelvetTokens.warmChampagne,
                    style: MidnightVelvetTokens.bodyMedium.copyWith(
                      color: MidnightVelvetTokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: Platform.isWindows
                          ? r'e.g. C:\Users\Username\Music'
                          : 'e.g. /home/username/Music',
                      hintStyle: MidnightVelvetTokens.bodySmall.copyWith(
                        color: MidnightVelvetTokens.textMuted,
                      ),
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(
                'Cancel',
                style: MidnightVelvetTokens.bodySmall.copyWith(
                  fontWeight: FontWeight.w600,
                  color: MidnightVelvetTokens.textSecondary,
                ),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: MidnightVelvetTokens.velvetCrimson,
                foregroundColor: MidnightVelvetTokens.onAccent,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                ),
              ),
              onPressed: () async {
                final input = folderController.text.trim();
                if (input.isEmpty) return;
                if (!Directory(input).existsSync()) {
                  if (!ctx.mounted) return;
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text('Folder does not exist: $input'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  return;
                }
                Navigator.of(ctx).pop();
                await ref
                    .read(mediaLibraryServiceProvider.notifier)
                    .includeFolder(input);
              },
              child: Text(
                'Add & Scan',
                style: MidnightVelvetTokens.cardTitle.copyWith(
                  color: MidnightVelvetTokens.onAccent,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final songs = ref.watch(songsProvider);
    final albums = ref.watch(albumsProvider);
    final artists = ref.watch(artistsProvider);
    final folders = ref.watch(foldersProvider);
    final isLoading = ref.watch(loadingStateProvider);
    final favorites = ref.watch(favoritesProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final currentTrack =
        ref.watch(playerControllerProvider.select((s) => s.currentTrack));
    final isPlaying = ref.watch(playerControllerProvider
        .select((s) => s.status == PlaybackStatus.playing));
    final loadingTrackId =
        ref.watch(playerControllerProvider.select((s) => s.loadingTrackId));

    final filteredSongs = _filterQuery.isEmpty
        ? songs
        : songs.where((s) {
            return s.title.toLowerCase().contains(_filterQuery) ||
                s.artist.toLowerCase().contains(_filterQuery) ||
                s.album.toLowerCase().contains(_filterQuery);
          }).toList();

    final filteredAlbums = _filterQuery.isEmpty
        ? albums
        : albums.where((a) {
            return a.title.toLowerCase().contains(_filterQuery) ||
                a.artist.toLowerCase().contains(_filterQuery);
          }).toList();

    final filteredArtists = _filterQuery.isEmpty
        ? artists
        : artists.where((a) {
            return a.name.toLowerCase().contains(_filterQuery);
          }).toList();

    final filteredFolders = _filterQuery.isEmpty
        ? folders
        : folders.where((f) {
            return f.name.toLowerCase().contains(_filterQuery) ||
                f.path.toLowerCase().contains(_filterQuery);
          }).toList();

    final tabLabels = <CatalogTab, String>{
      CatalogTab.tracks: 'Tracks (${songs.length})',
      CatalogTab.albums: 'Albums (${albums.length})',
      CatalogTab.artists: 'Artists (${artists.length})',
      CatalogTab.folders: 'Folders (${folders.length})',
    };

    return ColoredBox(
      color: MidnightVelvetTokens.canvasBase,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DesktopPageHeader(
              title: 'Your Library',
              subtitle:
                  '${songs.length} ${songs.length == 1 ? 'track' : 'tracks'} · ${albums.length} ${albums.length == 1 ? 'album' : 'albums'}',
              actions: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: MidnightVelvetTokens.textPrimary,
                    backgroundColor: MidnightVelvetTokens.surfacePrimary,
                    side: const BorderSide(
                      color: MidnightVelvetTokens.borderStrong,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                  onPressed: isLoading
                      ? null
                      : () => ref
                          .read(mediaLibraryServiceProvider.notifier)
                          .scanDevice(forceRefresh: true),
                  icon: isLoading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: MidnightVelvetTokens.warmChampagne,
                          ),
                        )
                      : const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(
                    'Rescan',
                    style: MidnightVelvetTokens.bodySmall.copyWith(
                      fontWeight: FontWeight.w600,
                      color: MidnightVelvetTokens.textPrimary,
                    ),
                  ),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: MidnightVelvetTokens.velvetCrimson,
                    foregroundColor: MidnightVelvetTokens.onAccent,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                  onPressed: () => _showAddFolderDialog(context),
                  icon: const Icon(
                    Icons.folder_open_rounded,
                    size: 16,
                    color: MidnightVelvetTokens.onAccent,
                  ),
                  label: Text(
                    'Add Music Folder',
                    style: MidnightVelvetTokens.bodySmall.copyWith(
                      fontWeight: FontWeight.w600,
                      color: MidnightVelvetTokens.onAccent,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            LayoutBuilder(
              builder: (context, constraints) {
                final filterBar = DesktopFilterBar(
                  filters: tabLabels.values.toList(),
                  selected: tabLabels[_activeTab]!,
                  onSelected: (label) {
                    final matched = tabLabels.entries
                        .firstWhere((e) => e.value == label)
                        .key;
                    setState(() => _activeTab = matched);
                  },
                );

                final filterField = _buildFilterField();

                if (constraints.maxWidth < 640) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      filterBar,
                      const SizedBox(height: 10),
                      filterField,
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: filterBar),
                    const SizedBox(width: 12),
                    SizedBox(width: 220, child: filterField),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: MidnightVelvetTokens.surfacePrimary,
                  borderRadius:
                      BorderRadius.circular(MidnightVelvetTokens.radiusMd),
                  border: Border.all(
                    color: MidnightVelvetTokens.borderSubtle,
                    width: 1.0,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: _activeTab == CatalogTab.tracks
                    ? _buildTracksTable(
                        allSongsCount: songs.length,
                        songs: filteredSongs,
                        currentTrack: currentTrack,
                        isPlaying: isPlaying,
                        loadingTrackId: loadingTrackId,
                        favorites: favorites,
                        controller: controller,
                      )
                    : _activeTab == CatalogTab.albums
                        ? _buildAlbumsGrid(
                            allAlbumsCount: albums.length,
                            albums: filteredAlbums,
                            allSongs: songs,
                            currentTrack: currentTrack,
                            isPlaying: isPlaying,
                            controller: controller,
                          )
                        : _activeTab == CatalogTab.artists
                            ? _buildArtistsGrid(
                                allArtistsCount: artists.length,
                                artists: filteredArtists,
                              )
                            : _buildFoldersList(
                                allFoldersCount: folders.length,
                                folders: filteredFolders,
                              ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterField() {
    return ListenableBuilder(
      listenable: _filterFocusNode,
      builder: (context, child) {
        final hasFocus = _filterFocusNode.hasFocus;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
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
      child: Row(
        children: [
          const Icon(
            Icons.filter_list_rounded,
            size: 16,
            color: MidnightVelvetTokens.textMuted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _filterController,
              focusNode: _filterFocusNode,
              cursorColor: MidnightVelvetTokens.warmChampagne,
              style: MidnightVelvetTokens.bodySmall.copyWith(
                color: MidnightVelvetTokens.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: 'Filter library...',
                hintStyle: MidnightVelvetTokens.bodySmall.copyWith(
                  color: MidnightVelvetTokens.textMuted,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (_filterQuery.isNotEmpty)
            IconButton(
              tooltip: 'Clear filter',
              onPressed: () => _filterController.clear(),
              icon: const Icon(
                Icons.close_rounded,
                size: 14,
                color: MidnightVelvetTokens.textSecondary,
              ),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.zero,
                minimumSize: const Size(22, 22),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTracksTable({
    required int allSongsCount,
    required List<MediaSong> songs,
    required dynamic currentTrack,
    required bool isPlaying,
    required String? loadingTrackId,
    required List<Track> favorites,
    required PlayerController controller,
  }) {
    if (allSongsCount == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DesktopStateBox(
            icon: Icons.library_music_outlined,
            title: 'No local music yet',
            subtitle:
                'Add a music folder or rescan to index audio files on this machine.',
            actionLabel: 'Add Music Folder',
            onAction: () => _showAddFolderDialog(context),
          ),
        ),
      );
    }

    if (songs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DesktopStateBox(
            icon: Icons.search_off_rounded,
            title: 'No matching tracks',
            subtitle: 'No tracks match "${_filterController.text.trim()}".',
            actionLabel: 'Clear filter',
            onAction: () => _filterController.clear(),
          ),
        ),
      );
    }

    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final rowWidth = constraints.maxWidth - 24;
            final showAlbumColumn = rowWidth >= 560;
            final showFormatColumn = rowWidth >= 420;

            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              decoration: const BoxDecoration(
                color: MidnightVelvetTokens.surfaceRecessed,
                border: Border(
                  bottom: BorderSide(color: MidnightVelvetTokens.borderSubtle),
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Center(
                      child: Text('#', style: MidnightVelvetTokens.labelMicro),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const SizedBox(width: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 4,
                    child: Text('TITLE / ARTIST',
                        style: MidnightVelvetTokens.labelMicro),
                  ),
                  if (showAlbumColumn) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: Text('ALBUM',
                          style: MidnightVelvetTokens.labelMicro),
                    ),
                  ],
                  if (showFormatColumn) ...[
                    const SizedBox(width: 10),
                    Text('FORMAT', style: MidnightVelvetTokens.labelMicro),
                  ],
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 44,
                    child: Text(
                      'TIME',
                      style: MidnightVelvetTokens.labelMicro,
                      textAlign: TextAlign.right,
                    ),
                  ),
                  const SizedBox(width: 64),
                ],
              ),
            );
          },
        ),
        Expanded(
          child: Scrollbar(
            controller: _scrollController,
            child: ListView.separated(
              controller: _scrollController,
              padding: const EdgeInsets.all(12),
              itemCount: songs.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final song = songs[index];
                final isActive =
                    isSameTrackId(currentTrack?.id?.toString(), song.id);
                final isTrackLoading = loadingTrackId != null &&
                    isSameTrackId(loadingTrackId, song.id);
                final isFav =
                    favorites.any((f) => isSameTrackId(f.id, song.id));

                return DesktopTrackRow(
                  index: index + 1,
                  track: song,
                  isActive: isActive,
                  isPlaying: isActive && isPlaying,
                  isLoading: isTrackLoading,
                  isFavorited: isFav,
                  albumOverride: song.album.isNotEmpty ? song.album : null,
                  sourceTag: _resolveFormatLabel(song.filePath),
                  onTap: isTrackLoading
                      ? null
                      : () => controller.selectTrack(
                            song,
                            songs,
                            playingFrom: 'Your Library',
                          ),
                  onFavoriteTap: () {
                    final favNotifier = ref.read(favoritesProvider.notifier);
                    if (isFav) {
                      favNotifier.removeFavorite(song.id);
                    } else {
                      favNotifier.addFavorite(_toTrack(song));
                    }
                  },
                  onAddToQueueTap: () => controller.addTrackToQueue(song),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAlbumsGrid({
    required int allAlbumsCount,
    required List<MediaAlbum> albums,
    required List<MediaSong> allSongs,
    required dynamic currentTrack,
    required bool isPlaying,
    required PlayerController controller,
  }) {
    if (allAlbumsCount == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DesktopStateBox(
            icon: Icons.album_outlined,
            title: 'No local music yet',
            subtitle:
                'Add a music folder or rescan to discover albums in your library.',
            actionLabel: 'Add Music Folder',
            onAction: () => _showAddFolderDialog(context),
          ),
        ),
      );
    }

    if (albums.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DesktopStateBox(
            icon: Icons.search_off_rounded,
            title: 'No matching albums',
            subtitle: 'No albums match "${_filterController.text.trim()}".',
            actionLabel: 'Clear filter',
            onAction: () => _filterController.clear(),
          ),
        ),
      );
    }

    return Scrollbar(
      controller: _scrollController,
      child: GridView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 200,
          mainAxisSpacing: 20,
          crossAxisSpacing: 16,
          childAspectRatio: 0.74,
        ),
        itemCount: albums.length,
        itemBuilder: (context, index) {
          final album = albums[index];
          final albumSongs = allSongs
              .where((s) =>
                  s.album.trim().toLowerCase() ==
                  album.title.trim().toLowerCase())
              .toList();
          final isActive = currentTrack != null &&
              albumSongs.any(
                  (s) => isSameTrackId(currentTrack.id?.toString(), s.id));

          return DesktopArtworkCard(
            item: albumSongs.firstOrNull,
            imageUrl: album.artworkPath.isNotEmpty ? album.artworkPath : null,
            title: album.title,
            subtitle:
                '${album.artist} · ${album.trackCount} ${album.trackCount == 1 ? 'track' : 'tracks'}',
            isActive: isActive,
            isPlaying: isActive && isPlaying,
            onTap: albumSongs.isEmpty
                ? null
                : () => controller.selectTrack(
                      albumSongs.first,
                      albumSongs,
                      playingFrom: album.title,
                    ),
          );
        },
      ),
    );
  }

  Widget _buildArtistsGrid({
    required int allArtistsCount,
    required List<MediaArtist> artists,
  }) {
    if (allArtistsCount == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DesktopStateBox(
            icon: Icons.person_outline_rounded,
            title: 'No local music yet',
            subtitle:
                'Add a music folder or rescan to discover artists in your library.',
            actionLabel: 'Add Music Folder',
            onAction: () => _showAddFolderDialog(context),
          ),
        ),
      );
    }

    if (artists.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DesktopStateBox(
            icon: Icons.search_off_rounded,
            title: 'No matching artists',
            subtitle: 'No artists match "${_filterController.text.trim()}".',
            actionLabel: 'Clear filter',
            onAction: () => _filterController.clear(),
          ),
        ),
      );
    }

    return Scrollbar(
      controller: _scrollController,
      child: GridView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 170,
          mainAxisSpacing: 20,
          crossAxisSpacing: 16,
          childAspectRatio: 0.78,
        ),
        itemCount: artists.length,
        itemBuilder: (context, index) {
          final artist = artists[index];
          final artPath = artist.artworkPath;

          return DesktopArtistCard(
            name: artist.name,
            subtitle:
                '${artist.trackCount} ${artist.trackCount == 1 ? 'track' : 'tracks'}',
            imageUrl: (artPath != null && artPath.isNotEmpty) ? artPath : null,
            size: 100,
            onTap: () {
              setState(() {
                _activeTab = CatalogTab.tracks;
                _filterController.text = artist.name;
              });
            },
          );
        },
      ),
    );
  }

  Widget _buildFoldersList({
    required int allFoldersCount,
    required List<MediaFolder> folders,
  }) {
    if (allFoldersCount == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DesktopStateBox(
            icon: Icons.folder_open_rounded,
            title: 'No local music yet',
            subtitle:
                'Add a music folder to start indexing tracks on your device.',
            actionLabel: 'Add Music Folder',
            onAction: () => _showAddFolderDialog(context),
          ),
        ),
      );
    }

    if (folders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DesktopStateBox(
            icon: Icons.search_off_rounded,
            title: 'No matching folders',
            subtitle: 'No folders match "${_filterController.text.trim()}".',
            actionLabel: 'Clear filter',
            onAction: () => _filterController.clear(),
          ),
        ),
      );
    }

    return Scrollbar(
      controller: _scrollController,
      child: ListView.separated(
        controller: _scrollController,
        padding: const EdgeInsets.all(16),
        itemCount: folders.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final folder = folders[index];
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: MidnightVelvetTokens.surfaceElevated,
              borderRadius:
                  BorderRadius.circular(MidnightVelvetTokens.radiusMd),
              border: Border.all(color: MidnightVelvetTokens.borderSubtle),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.folder_rounded,
                  color: MidnightVelvetTokens.warmChampagne,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        folder.name,
                        style: MidnightVelvetTokens.cardTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        folder.path,
                        style: MidnightVelvetTokens.monoTime,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: MidnightVelvetTokens.surfaceRecessed,
                    borderRadius:
                        BorderRadius.circular(MidnightVelvetTokens.radiusXs),
                    border:
                        Border.all(color: MidnightVelvetTokens.borderSubtle),
                  ),
                  child: Text(
                    '${folder.trackCount} ${folder.trackCount == 1 ? 'track' : 'tracks'}',
                    style: MidnightVelvetTokens.monoBadge,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _resolveFormatLabel(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.flac')) return 'FLAC';
    if (lower.endsWith('.wav')) return 'WAV';
    if (lower.endsWith('.m4a')) return 'M4A';
    if (lower.endsWith('.mp3')) return 'MP3';
    if (lower.endsWith('.ogg')) return 'OGG';
    if (lower.endsWith('.opus')) return 'OPUS';
    if (lower.endsWith('.aac')) return 'AAC';
    if (lower.endsWith('.wma')) return 'WMA';
    return 'AUDIO';
  }
}
