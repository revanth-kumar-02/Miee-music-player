import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../app/theme/app_colors.dart';
import '../../../core/audio/providers.dart';
import '../../artwork/presentation/miee_artwork_image.dart';
import '../../../shared/widgets/miee_brand_header.dart';
import '../domain/discover_category.dart';
import '../providers/discover_providers.dart';

class DiscoverFeedPage extends ConsumerWidget {
  final DiscoverCategory category;

  const DiscoverFeedPage({super.key, required this.category});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(discoverFeedProvider(category));
    final notifier = ref.read(discoverFeedProvider(category).notifier);

    return Scaffold(
      backgroundColor: context.colors.backgroundPrimary,
      body: Column(
        children: [
          MieeBrandHeader(
            title: category.title,
          ),
          if (category.subcategories.isNotEmpty)
            SizedBox(
              height: 46,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                itemCount: category.subcategories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final sub = category.subcategories[index];
                  final selected = state.selectedSubcategory == sub;
                  return ChoiceChip(
                    label: Text(sub),
                    selected: selected,
                    onSelected: (_) => notifier.selectSubcategory(sub),
                    selectedColor: context.colors.accentCobalt,
                    backgroundColor: context.colors.surfaceInput,
                    labelStyle: GoogleFonts.geist(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? Colors.white : context.colors.textPrimary,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: BorderSide.none,
                    ),
                    showCheckmark: false,
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    category.subtitle,
                    style: GoogleFonts.geist(
                      fontSize: 12.5,
                      color: context.colors.textSecondary,
                    ),
                  ),
                ),
                if (!state.isLoading && state.tracks.isNotEmpty)
                  Text(
                    '${state.tracks.length} tracks',
                    style: GoogleFonts.geist(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: context.colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _buildBody(context, ref, state, notifier),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    DiscoverFeedState state,
    DiscoverFeedNotifier notifier,
  ) {
    if (state.isLoading && state.tracks.isEmpty) {
      return Center(
        child: CircularProgressIndicator(color: context.colors.accentCobalt),
      );
    }

    if (state.error != null && state.tracks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                state.error!,
                textAlign: TextAlign.center,
                style: GoogleFonts.geist(
                  fontSize: 14,
                  color: context.colors.textPrimary,
                ),
              ),
              SizedBox(height: 12),
              FilledButton(
                onPressed: notifier.retry,
                style: FilledButton.styleFrom(
                  backgroundColor: context.colors.accentCobalt,
                ),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (state.tracks.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No matching tracks found right now.',
            style: GoogleFonts.geist(
              fontSize: 14,
              color: context.colors.textSecondary,
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: context.colors.accentCobalt,
      onRefresh: () => notifier.loadInitial(forceRefresh: true),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
        itemCount: state.tracks.length + (state.hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == state.tracks.length) {
            if (!state.isLoadingMore) {
              Future.microtask(notifier.loadMore);
            }
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.colors.accentCobalt,
                  ),
                ),
              ),
            );
          }

          final track = state.tracks[index];
          return ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            leading: MieeArtworkImage(
              explicitUrl: track.imageUrl,
              width: 52,
              height: 52,
              borderRadius: BorderRadius.circular(10),
              fit: BoxFit.cover,
            ),
            title: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.geist(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: context.colors.textPrimary,
              ),
            ),
            subtitle: Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.geist(
                fontSize: 12.5,
                color: context.colors.textSecondary,
              ),
            ),
            trailing: track.duration.isNotEmpty
                ? Text(
                    track.duration,
                    style: GoogleFonts.geist(
                      fontSize: 12,
                      color: context.colors.textSecondary,
                    ),
                  )
                : null,
            onTap: () {
              ref.read(playerControllerProvider.notifier).setQueue(
                    state.tracks,
                    startIndex: index,
                  );
            },
          );
        },
      ),
    );
  }
}
