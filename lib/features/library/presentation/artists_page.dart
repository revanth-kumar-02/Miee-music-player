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

class ArtistsPage extends ConsumerStatefulWidget {
  const ArtistsPage({super.key});

  @override
  ConsumerState<ArtistsPage> createState() => _ArtistsPageState();
}

class _ArtistsPageState extends ConsumerState<ArtistsPage> {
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
    final artists = ref.watch(artistsProvider);
    final followedState = ref.watch(followedArtistsProvider);

    final query = _searchController.text.toLowerCase().trim();
    final filteredFollowed = followedState.items.where((artist) {
      return artist.name.toLowerCase().contains(query);
    }).toList();
    final filteredArtists = artists.where((artist) {
      return artist.name.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: context.colors.backgroundPrimary,
      appBar: AppHeader(
        title: 'Artists',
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
                  placeholder: 'Search artists...',
                  onSubmitted: (_) {},
                ),
              ),
            ),

            // Followed Artists (Cloud-Synced)
            if (followedState.isLoading ||
                followedState.errorMessage != null ||
                filteredFollowed.isNotEmpty)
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
                            'Followed Artists',
                            style: AppTypography.bodyLarge.copyWith(
                              color: context.colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          if (followedState.isLoading)
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: context.colors.accentCobalt,
                              ),
                            )
                          else if (followedState.errorMessage != null)
                            TextButton(
                              onPressed: () => ref
                                  .read(followedArtistsProvider.notifier)
                                  .refresh(),
                              child: const Text('Retry'),
                            ),
                        ],
                      ),
                      if (followedState.errorMessage != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            followedState.errorMessage!,
                            style: AppTypography.bodySmall.copyWith(
                              color: Colors.redAccent,
                            ),
                          ),
                        ),
                      ...filteredFollowed.map(
                        (FollowedArtist artist) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: ClipOval(
                            child: MieeArtworkImage(
                              explicitUrl: artist.artworkUrl,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                            ),
                          ),
                          title: Text(
                            artist.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodyMedium.copyWith(
                              color: context.colors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            'Artist',
                            style: AppTypography.bodySmall.copyWith(
                              color: context.colors.textSecondary,
                            ),
                          ),
                          trailing: TextButton(
                            onPressed: () => ref
                                .read(followedArtistsProvider.notifier)
                                .unfollowArtist(artist.artistKey),
                            child: const Text('Following'),
                          ),
                          onTap: () => context.push(
                            '/artist-detail',
                            extra: {'name': artist.name},
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            if (filteredArtists.isEmpty && filteredFollowed.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  title: 'No artists found',
                  message: 'Try checking your search query.',
                  icon: Icons.person_outline,
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.only(
                  left: AppSpacing.marginMobile,
                  right: AppSpacing.marginMobile,
                  bottom: 120.0,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final artist = filteredArtists[index];
                      final hasArt = artist.artworkPath != null &&
                          artist.artworkPath!.isNotEmpty;

                      return Padding(
                        padding: EdgeInsets.symmetric(vertical: 8.0),
                        child: ListTile(
                          leading: CircleAvatar(
                            radius: 28.0,
                            backgroundColor: context.colors.surfaceInput,
                            backgroundImage: hasArt
                                ? FileImage(File(artist.artworkPath!))
                                : null,
                            child: !hasArt
                                ? Icon(Icons.person,
                                    color: context.colors.textSecondary)
                                : null,
                          ),
                          title: Text(
                            artist.name,
                            style: AppTypography.bodyMedium.copyWith(
                              color: context.colors.textPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            '${artist.trackCount} track${artist.trackCount != 1 ? 's' : ''} · ${artist.albumCount} album${artist.albumCount != 1 ? 's' : ''}',
                            style: AppTypography.labelSmall.copyWith(
                              color: context.colors.textSecondary,
                            ),
                          ),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () => context.push('/artist/${artist.id}'),
                        ),
                      );
                    },
                    childCount: filteredArtists.length,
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
