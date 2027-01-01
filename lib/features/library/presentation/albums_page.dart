import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../shared/widgets/widgets.dart';
import '../../media/providers/media_providers.dart';
import '../../../core/widgets/empty_state.dart';
import '../../artwork/presentation/miee_artwork_image.dart';
import '../domain/cloud_library_models.dart';
import '../providers/cloud_library_providers.dart';

class AlbumsPage extends ConsumerStatefulWidget {
  const AlbumsPage({super.key});

  @override
  ConsumerState<AlbumsPage> createState() => _AlbumsPageState();
}

class _AlbumsPageState extends ConsumerState<AlbumsPage> {
  final TextEditingController _searchController = TextEditingController();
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

  @override
  Widget build(BuildContext context) {
    final albums = ref.watch(albumsProvider);
    final savedState = ref.watch(savedAlbumsProvider);

    final query = _searchController.text.toLowerCase().trim();
    final filteredSaved = savedState.items.where((album) {
      return album.title.toLowerCase().contains(query) ||
          album.artistsDisplay.toLowerCase().contains(query);
    }).toList();
    final filteredAlbums = albums.where((album) {
      return album.title.toLowerCase().contains(query) ||
          album.artist.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: context.colors.backgroundPrimary,
      appBar: AppHeader(
        title: 'Albums',
        isScrolled: _isScrolled,
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const BouncingScrollPhysics(),
          slivers: [
            // Search Bar
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.marginMobile,
                  vertical: AppSpacing.md,
                ),
                child: AppSearchBar(
                  controller: _searchController,
                  placeholder: 'Search albums...',
                  onSubmitted: (_) {},
                ),
              ),
            ),

            // Saved Albums (Cloud-Synced)
            if (savedState.isLoading ||
                savedState.errorMessage != null ||
                filteredSaved.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.marginMobile,
                    AppSpacing.xs,
                    AppSpacing.marginMobile,
                    AppSpacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Saved Albums',
                            style: AppTypography.bodyLarge.copyWith(
                              color: context.colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          if (savedState.isLoading)
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: context.colors.accentCobalt,
                              ),
                            )
                          else if (savedState.errorMessage != null)
                            TextButton(
                              onPressed: () => ref
                                  .read(savedAlbumsProvider.notifier)
                                  .refresh(),
                              child: const Text('Retry'),
                            ),
                        ],
                      ),
                      if (savedState.errorMessage != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            savedState.errorMessage!,
                            style: AppTypography.bodySmall.copyWith(
                              color: Colors.redAccent,
                            ),
                          ),
                        ),
                      ...filteredSaved.map(
                        (SavedAlbum album) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: MieeArtworkImage(
                              explicitUrl: album.artworkUrl,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                            ),
                          ),
                          title: Text(
                            album.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodyMedium.copyWith(
                              color: context.colors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            album.releaseYear != null
                                ? '${album.artistsDisplay} • ${album.releaseYear}'
                                : album.artistsDisplay,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodySmall.copyWith(
                              color: context.colors.textSecondary,
                            ),
                          ),
                          trailing: IconButton(
                            tooltip: 'Remove from Saved Albums',
                            icon: Icon(
                              Icons.bookmark_remove_outlined,
                              color: context.colors.accentCobalt,
                            ),
                            onPressed: () => ref
                                .read(savedAlbumsProvider.notifier)
                                .removeAlbum(album.albumKey),
                          ),
                          onTap: () => context.push(
                            '/album-detail',
                            extra: {
                              'title': album.title,
                              'artist': album.artistsDisplay,
                              'artworkUrl': album.artworkUrl,
                              'releaseYear': album.releaseYear,
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            if (filteredAlbums.isEmpty && filteredSaved.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  title: 'No albums found',
                  message: 'Try checking your search query.',
                  icon: Icons.album_outlined,
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.only(
                  left: AppSpacing.marginMobile,
                  right: AppSpacing.marginMobile,
                  bottom: 120.0,
                ),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 16.0,
                    mainAxisSpacing: 16.0,
                    childAspectRatio: 0.75,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final album = filteredAlbums[index];
                      final hasArt = album.artworkPath.isNotEmpty;

                      return GestureDetector(
                        onTap: () => context.push('/album/${album.id}'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: context.colors.surfaceInput,
                                  borderRadius: BorderRadius.circular(16.0),
                                  image: hasArt
                                      ? DecorationImage(
                                          image: FileImage(
                                              File(album.artworkPath)),
                                          fit: BoxFit.cover,
                                        )
                                      : null,
                                ),
                                alignment: Alignment.center,
                                child: !hasArt
                                    ? Icon(
                                        Icons.album,
                                        size: 48.0,
                                        color: context.colors.textSecondary,
                                      )
                                    : null,
                              ),
                            ),
                            SizedBox(height: 8.0),
                            Text(
                              album.title,
                              style: AppTypography.bodyMedium.copyWith(
                                color: context.colors.textPrimary,
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            SizedBox(height: 2.0),
                            Text(
                              '${album.artist} · ${album.trackCount} track${album.trackCount != 1 ? 's' : ''}',
                              style: AppTypography.labelSmall.copyWith(
                                color: context.colors.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      );
                    },
                    childCount: filteredAlbums.length,
                  ),
                ),
              ),
            const SliverToBoxAdapter(
              child: SizedBox(height: 120.0),
            ),
          ],
        ),
      ),
    );
  }
}
