import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/providers.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';
import '../../../playlists/domain/playlist_model.dart';
import '../../../playlists/providers/playlist_providers.dart';
import '../../../recommendations/domain/daily_mix.dart';
import '../../../recommendations/presentation/daily_mix_playback_helper.dart';
import '../../../recommendations/providers/daily_mix_providers.dart';
import '../widgets/desktop_components.dart';

/// Redesigned Desktop Mixes & Playlists screen using solid Midnight Velvet
/// surfaces, responsive multi-column grids, and square artwork geometry.
class DesktopCratesView extends ConsumerWidget {
  final VoidCallback? onOpenCatalog;
  final void Function(String query)? onSearchQuery;

  const DesktopCratesView({
    super.key,
    this.onOpenCatalog,
    this.onSearchQuery,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dailyMixAsync = ref.watch(dailyMixSnapshotProvider);
    final playlists = ref.watch(allPlaylistsProvider);

    return Scaffold(
      backgroundColor: MidnightVelvetTokens.desktopCanvas,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const DesktopPageHeader(
              title: 'Mixes & Playlists',
              subtitle: 'Daily mixes from your listening and saved playlists',
            ),
            const SizedBox(height: 28),

            // ── 1. Daily Mixes Responsive Grid ─────────────────────────
            const DesktopSectionHeader(title: 'Daily Mixes'),
            const SizedBox(height: 14),
            dailyMixAsync.when(
              data: (snapshot) {
                final mixes = snapshot.mixes;
                if (mixes.isEmpty) {
                  return const DesktopStateBox(
                    icon: Icons.album_outlined,
                    title: 'No daily mixes yet',
                    subtitle: 'Play a few tracks to generate personalized mixes.',
                  );
                }
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 215,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                    childAspectRatio: 0.77,
                  ),
                  itemCount: mixes.length,
                  itemBuilder: (context, index) =>
                      _buildDailyMixCard(ref, mixes[index]),
                );
              },
              loading: () => const DesktopStateBox(
                isLoading: true,
                title: 'Loading daily mixes...',
              ),
              error: (_, __) => const DesktopStateBox(
                icon: Icons.error_outline_rounded,
                title: 'Daily mixes currently unavailable',
              ),
            ),

            const SizedBox(height: 32),

            // ── 2. Quick Explore Responsive Grid ───────────────────────
            const DesktopSectionHeader(title: 'Quick Explore'),
            const SizedBox(height: 14),
            GridView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 380,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
                mainAxisExtent: 74,
              ),
              children: [
                _buildExploreCard(
                  title: 'Late Night Velvet',
                  subtitle: 'Search ambient & downtempo tracks',
                  actionLabel: 'Search',
                  icon: Icons.nightlife_rounded,
                  onTap: () => onSearchQuery?.call('late night chill ambient'),
                ),
                _buildExploreCard(
                  title: 'Studio Pure Direct',
                  subtitle: 'Browse local audio files on this PC',
                  actionLabel: 'Catalog',
                  icon: Icons.folder_outlined,
                  onTap: onOpenCatalog,
                ),
                _buildExploreCard(
                  title: 'Deep Obsidian Focus',
                  subtitle: 'Search instrumental & synth tracks',
                  actionLabel: 'Search',
                  icon: Icons.bolt_rounded,
                  onTap: () => onSearchQuery?.call('instrumental focus synth'),
                ),
              ],
            ),

            const SizedBox(height: 32),

            // ── 3. Your Playlists ──────────────────────────────────────
            const DesktopSectionHeader(title: 'Your Playlists'),
            const SizedBox(height: 14),
            if (playlists.isEmpty)
              const DesktopStateBox(
                icon: Icons.queue_music_rounded,
                title: 'No playlists yet',
                subtitle: 'Save tracks or create a playlist to see it here.',
              )
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 300,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                  mainAxisExtent: 74,
                ),
                itemCount: playlists.length,
                itemBuilder: (context, index) =>
                    _buildPlaylistCard(context, ref, playlists[index]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDailyMixCard(WidgetRef ref, DailyMix mix) {
    final leadTrack = mix.tracks.isNotEmpty ? mix.tracks.first : null;
    final artistLine = mix.tracks.isNotEmpty
        ? mix.tracks
            .map((t) => t.artist)
            .where((a) => a.isNotEmpty)
            .toSet()
            .take(2)
            .join(', ')
        : mix.subtitle;

    return DesktopArtworkCard(
      title: mix.title,
      subtitle:
          '${mix.tracks.length} tracks${artistLine.isNotEmpty ? ' • $artistLine' : ''}',
      onTap: () =>
          ref.read(playerControllerProvider.notifier).playDailyMix(mix),
      artwork: leadTrack != null
          ? MieeArtworkImage(musicItem: leadTrack, fit: BoxFit.cover)
          : Container(
              color: MidnightVelvetTokens.desktopSurfaceElevated,
              child: const Center(
                child: Icon(
                  Icons.album_rounded,
                  size: 36,
                  color: MidnightVelvetTokens.desktopTextMuted,
                ),
              ),
            ),
    );
  }

  Widget _buildExploreCard({
    required String title,
    required String subtitle,
    required String actionLabel,
    required IconData icon,
    VoidCallback? onTap,
  }) {
    return DesktopPlaylistCard(
      leading: Container(
        color: MidnightVelvetTokens.desktopSurfaceElevated,
        child: Icon(
          icon,
          color: MidnightVelvetTokens.desktopChampagne,
          size: 22,
        ),
      ),
      title: title,
      subtitle: subtitle,
      onTap: onTap,
      trailing: Text(
        actionLabel,
        style: MidnightVelvetTokens.fontMonoTelemetry.copyWith(
          fontSize: 11,
          color: MidnightVelvetTokens.desktopChampagne,
        ),
      ),
    );
  }

  Widget _buildPlaylistCard(
    BuildContext context,
    WidgetRef ref,
    PlaylistModel playlist,
  ) {
    final leadTrack = playlist.tracks.isNotEmpty ? playlist.tracks.first : null;
    return DesktopPlaylistCard(
      leading: leadTrack != null
          ? MieeArtworkImage(musicItem: leadTrack, fit: BoxFit.cover)
          : Container(
              color: MidnightVelvetTokens.desktopSurfaceElevated,
              child: const Icon(
                Icons.queue_music_rounded,
                color: MidnightVelvetTokens.desktopChampagne,
                size: 22,
              ),
            ),
      title: playlist.name,
      subtitle: '${playlist.tracks.length} tracks',
      onTap: () {
        if (playlist.tracks.isNotEmpty) {
          ref.read(playerControllerProvider.notifier).setQueue(
                playlist.tracks,
                startIndex: 0,
                playingFrom: playlist.name,
              );
          return;
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Playlist "${playlist.name}" has no tracks yet.'),
              duration: const Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
      },
      trailing: playlist.tracks.isNotEmpty
          ? const Icon(
              Icons.play_arrow_rounded,
              size: 18,
              color: MidnightVelvetTokens.desktopTextSecondary,
            )
          : null,
    );
  }
}
