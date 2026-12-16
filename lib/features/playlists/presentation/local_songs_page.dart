import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../shared/widgets/widgets.dart';
import '../../../core/audio/providers.dart';
import '../../media/providers/media_providers.dart';
import '../../library/providers/library_providers.dart';
import 'widgets/add_to_playlist_sheet.dart';

enum _SortOption { title, artist, duration }

/// Dedicated Local Songs Screen that displays only scanned local device songs.
class LocalSongsPage extends ConsumerStatefulWidget {
  const LocalSongsPage({super.key});

  @override
  ConsumerState<LocalSongsPage> createState() => _LocalSongsPageState();
}

class _LocalSongsPageState extends ConsumerState<LocalSongsPage> {
  final TextEditingController _searchController = TextEditingController();
  _SortOption _sortOption = _SortOption.title;
  bool _isScrolled = false;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.offset > 10.0 && !_isScrolled) {
      setState(() => _isScrolled = true);
    } else if (_scrollController.offset <= 10.0 && _isScrolled) {
      setState(() => _isScrolled = false);
    }
  }

  int _parseDuration(String d) {
    final parts = d.split(':');
    if (parts.length == 2) {
      final minutes = int.tryParse(parts[0]) ?? 0;
      final seconds = int.tryParse(parts[1]) ?? 0;
      return minutes * 60 + seconds;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final localSongs = ref.watch(songsProvider);
    final currentPlayingSongId = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack?.id),
    );
    final bottomInset = MediaQuery.of(context).padding.bottom;

    final hasPermission = ref.watch(permissionStateProvider);
    final isLoading = ref.watch(loadingStateProvider);

    // 1. Filter local songs by search query
    final query = _searchController.text.toLowerCase().trim();
    final filteredSongs = localSongs.where((song) {
      return song.title.toLowerCase().contains(query) ||
          song.artist.toLowerCase().contains(query);
    }).toList();

    // 2. Sort filtered local songs
    switch (_sortOption) {
      case _SortOption.title:
        filteredSongs.sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        break;
      case _SortOption.artist:
        filteredSongs.sort(
            (a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
        break;
      case _SortOption.duration:
        filteredSongs.sort((a, b) =>
            _parseDuration(a.duration).compareTo(_parseDuration(b.duration)));
        break;
    }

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
        backgroundColor: context.colors.backgroundPrimary,
        appBar: AppHeader(
          title: 'Local Songs',
          isScrolled: _isScrolled,
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: context.colors.textPrimary),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/home');
              }
            },
            splashRadius: 20.0,
          ),
          actions: [
            IconButton(
              icon: Icon(Icons.refresh, color: context.colors.textPrimary),
              onPressed: () => ref
                  .read(mediaLibraryServiceProvider.notifier)
                  .scanDevice(forceRefresh: true),
              splashRadius: 20.0,
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              // Search & Sorting Controls
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.marginMobile,
                  vertical: AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        style: AppTypography.bodyMedium
                            .copyWith(color: context.colors.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Search songs...',
                          hintStyle: AppTypography.bodyMedium
                              .copyWith(color: context.colors.textSecondary),
                          prefixIcon: Icon(Icons.search,
                              size: 20.0, color: context.colors.textSecondary),
                          suffixIcon: _searchController.text.isNotEmpty
                              ? IconButton(
                                  icon: Icon(Icons.clear,
                                      size: 18.0,
                                      color: context.colors.textSecondary),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {});
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: context.colors.surfaceCard,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12.0),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 8.0),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    SizedBox(width: 12.0),
                    Container(
                      decoration: BoxDecoration(
                        color: context.colors.surfaceCard,
                        borderRadius: BorderRadius.circular(12.0),
                      ),
                      child: PopupMenuButton<_SortOption>(
                        icon:
                            Icon(Icons.sort, color: context.colors.textPrimary),
                        tooltip: 'Sort songs',
                        color: context.colors.surfaceCard,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12.0),
                        ),
                        onSelected: (opt) => setState(() => _sortOption = opt),
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: _SortOption.title,
                            child: Text('Sort by Title',
                                style: TextStyle(color: context.colors.textPrimary)),
                          ),
                          const PopupMenuItem(
                            value: _SortOption.artist,
                            child: Text('Sort by Artist',
                                style: TextStyle(color: context.colors.textPrimary)),
                          ),
                          const PopupMenuItem(
                            value: _SortOption.duration,
                            child: Text('Sort by Duration',
                                style: TextStyle(color: context.colors.textPrimary)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Song list
              Expanded(
                child: isLoading
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            CircularProgressIndicator(
                                color: context.colors.accentCobalt),
                            AppSpacing.heightMd,
                            Text(
                              'Scanning device for music...',
                              style: AppTypography.bodyMedium
                                  .copyWith(color: context.colors.textSecondary),
                            ),
                          ],
                        ),
                      )
                    : !hasPermission
                        ? Center(
                            child: Padding(
                              padding:
                                  EdgeInsets.symmetric(horizontal: 24.0),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.security_outlined,
                                    size: 64.0,
                                    color: context.colors.textSecondary,
                                  ),
                                  AppSpacing.heightMd,
                                  Text(
                                    'Storage Permission Required',
                                    style:
                                        AppTypography.headlineMedium.copyWith(
                                      color: context.colors.textPrimary,
                                    ),
                                  ),
                                  AppSpacing.heightSm,
                                  Text(
                                    'Miee needs permission to scan your device for local audio files.',
                                    textAlign: TextAlign.center,
                                    style: AppTypography.bodyMedium.copyWith(
                                      color: context.colors.textSecondary,
                                    ),
                                  ),
                                  AppSpacing.heightLg,
                                  FilledButton.icon(
                                    onPressed: () async {
                                      final hasPerm = await ref
                                          .read(mediaRepositoryProvider)
                                          .checkAndRequestPermissions();
                                      if (!hasPerm) {
                                        await openAppSettings();
                                      } else {
                                        await ref
                                            .read(mediaLibraryServiceProvider
                                                .notifier)
                                            .scanDevice(forceRefresh: true);
                                      }
                                    },
                                    icon: Icon(Icons.settings,
                                        color: Colors.white),
                                    label: Text('Grant Permission',
                                        style: TextStyle(color: Colors.white)),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: context.colors.accentCobalt,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 24.0, vertical: 12.0),
                                    ),
                                  ),
                                  SizedBox(height: 120.0 + bottomInset),
                                ],
                              ),
                            ),
                          )
                        : filteredSongs.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.music_note_outlined,
                                      size: 64.0,
                                      color: context.colors.textSecondary,
                                    ),
                                    AppSpacing.heightMd,
                                    Text(
                                      _searchController.text.isNotEmpty
                                          ? 'No search results'
                                          : 'No local songs',
                                      style:
                                          AppTypography.headlineMedium.copyWith(
                                        color: context.colors.textPrimary,
                                      ),
                                    ),
                                    AppSpacing.heightSm,
                                    Text(
                                      _searchController.text.isNotEmpty
                                          ? 'Try a different search query.'
                                          : 'Scanned songs on your device will appear here.',
                                      textAlign: TextAlign.center,
                                      style: AppTypography.bodyMedium.copyWith(
                                        color: context.colors.textSecondary,
                                      ),
                                    ),
                                    if (_searchController.text.isEmpty) ...[
                                      AppSpacing.heightLg,
                                      FilledButton.icon(
                                        onPressed: () => ref
                                            .read(mediaLibraryServiceProvider
                                                .notifier)
                                            .scanDevice(forceRefresh: true),
                                        icon: Icon(Icons.sync,
                                            color: Colors.white),
                                        label: Text('Scan Device',
                                            style:
                                                TextStyle(color: Colors.white)),
                                        style: FilledButton.styleFrom(
                                          backgroundColor: context.colors.accentCobalt,
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 24.0, vertical: 12.0),
                                        ),
                                      ),
                                    ],
                                    SizedBox(height: 120.0 + bottomInset),
                                  ],
                                ),
                              )
                            : ListView.builder(
                                controller: _scrollController,
                                physics: const BouncingScrollPhysics(),
                                padding: EdgeInsets.only(
                                  left: AppSpacing.marginMobile,
                                  right: AppSpacing.marginMobile,
                                  top: AppSpacing.sm,
                                  bottom: 120.0 + bottomInset,
                                ),
                                itemCount: filteredSongs.length,
                                itemBuilder: (context, index) {
                                  final song = filteredSongs[index];
                                  final isCurrentTrack =
                                      currentPlayingSongId == song.id;

                                  return Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 2.0),
                                    child: SongTile(
                                      title: song.title,
                                      artist: song.artist,
                                      duration: song.duration,
                                      imageUrl: song.artworkPath,
                                      isPlaying: isCurrentTrack,
                                      onTap: () {
                                        ref
                                            .read(playerControllerProvider
                                                .notifier)
                                            .selectTrack(song, filteredSongs);
                                        context.push('/player');
                                      },
                                      onMoreTap: () =>
                                          showAddToPlaylistSheet(context, song),
                                      onLongPress: () =>
                                          showAddToPlaylistSheet(context, song),
                                    ),
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
