import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../shared/widgets/widgets.dart';
import '../../media/providers/media_providers.dart';
import '../../../core/widgets/empty_state.dart';

class GenresPage extends ConsumerStatefulWidget {
  const GenresPage({super.key});

  @override
  ConsumerState<GenresPage> createState() => _GenresPageState();
}

class _GenresPageState extends ConsumerState<GenresPage> {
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
    final genres = ref.watch(genresProvider);

    final query = _searchController.text.toLowerCase().trim();
    final filteredGenres = genres.where((genre) {
      return genre.name.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: context.colors.backgroundPrimary,
      appBar: AppHeader(
        title: 'Genres',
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
                  placeholder: 'Search genres...',
                  onSubmitted: (_) {},
                ),
              ),
            ),

            if (filteredGenres.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  title: 'No genres found',
                  message: 'Try checking your search query.',
                  icon: Icons.music_note_outlined,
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
                      final genre = filteredGenres[index];

                      return Padding(
                        padding: EdgeInsets.symmetric(vertical: 4.0),
                        child: ListTile(
                          leading: Container(
                            width: 48.0,
                            height: 48.0,
                            decoration: BoxDecoration(
                              color: context.colors.surfaceInput,
                              borderRadius: BorderRadius.circular(12.0),
                            ),
                            child: Icon(Icons.music_note,
                                color: context.colors.textSecondary),
                          ),
                          title: Text(
                            genre.name,
                            style: AppTypography.bodyMedium.copyWith(
                              color: context.colors.textPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            '${genre.trackCount} track${genre.trackCount != 1 ? 's' : ''}',
                            style: AppTypography.labelSmall.copyWith(
                              color: context.colors.textSecondary,
                            ),
                          ),
                          trailing: Icon(Icons.chevron_right,
                              color: context.colors.textSecondary),
                          onTap: () => context.push('/genre/${genre.id}'),
                        ),
                      );
                    },
                    childCount: filteredGenres.length,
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
