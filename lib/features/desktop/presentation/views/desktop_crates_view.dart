import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/providers.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';
import '../../../playlists/domain/playlist_model.dart';
import '../../../playlists/providers/playlist_providers.dart';
import '../../../recommendations/domain/daily_mix.dart';
import '../../../recommendations/presentation/daily_mix_playback_helper.dart';
import '../../../recommendations/providers/daily_mix_providers.dart';

/// The Desktop "Crates & Mixes" studio catalog view.
/// Styled strictly to Midnight Velvet standards with vinyl record motifs,
/// dark card surfaces (#1A181E), and Ember/Champagne accents.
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
      backgroundColor: MidnightVelvetTokens.canvasBase,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header ────────────────────────────────────────────────
            Text(
              'Mixes & Playlists',
              style: MidnightVelvetTokens.fontDisplayLarge.copyWith(
                fontSize: 24,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Daily mixes from your listening and saved playlists',
              style: MidnightVelvetTokens.fontBodyMedium.copyWith(
                color: MidnightVelvetTokens.textSecondary,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),

            const SizedBox(height: 28),

            // ── Section 1: Daily Mixes ────────────────────────────────
            Text(
              'DAILY MIXES',
              style: MidnightVelvetTokens.fontSectionTitle.copyWith(
                fontSize: 13,
                letterSpacing: 1.1,
                color: MidnightVelvetTokens.textMuted,
              ),
            ),
            const SizedBox(height: 14),

            dailyMixAsync.when(
              data: (snapshot) {
                final mixes = snapshot.mixes;
                if (mixes.isEmpty) {
                  return _buildEmptyState(
                      'No daily mixes yet. Play a few tracks to generate them.');
                }
                return SizedBox(
                  height: 224,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    itemCount: mixes.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 16),
                    itemBuilder: (context, index) {
                      final mix = mixes[index];
                      return _buildDailyMixCard(context, ref, mix, index);
                    },
                  ),
                );
              },
              loading: () => const SizedBox(
                height: 224,
                child: Center(
                  child: CircularProgressIndicator(
                    color: MidnightVelvetTokens.primaryEmber,
                  ),
                ),
              ),
              error: (err, _) =>
                  _buildEmptyState('Daily mixes currently unavailable.'),
            ),

            const SizedBox(height: 36),

            // ── Section 2: Quick Explore ──────────────────────────────
            Text(
              'QUICK EXPLORE',
              style: MidnightVelvetTokens.fontSectionTitle.copyWith(
                fontSize: 13,
                letterSpacing: 1.1,
                color: MidnightVelvetTokens.textMuted,
              ),
            ),
            const SizedBox(height: 14),

            LayoutBuilder(
              builder: (context, constraints) {
                final crates = [
                  _buildCrateTile(
                    title: 'Late Night Velvet',
                    subtitle: 'Search ambient & downtempo tracks',
                    actionLabel: 'Search',
                    color: const Color(0xFF8B5CF6),
                    icon: Icons.nightlife_rounded,
                    onTap: () => onSearchQuery?.call('late night chill ambient'),
                  ),
                  _buildCrateTile(
                    title: 'Studio Pure Direct',
                    subtitle: 'Browse local audio files on this PC',
                    actionLabel: 'Catalog',
                    color: MidnightVelvetTokens.amberChampagne,
                    icon: Icons.folder_outlined,
                    onTap: onOpenCatalog,
                  ),
                  _buildCrateTile(
                    title: 'Deep Obsidian Focus',
                    subtitle: 'Search instrumental & synth tracks',
                    actionLabel: 'Search',
                    color: MidnightVelvetTokens.primaryEmber,
                    icon: Icons.bolt_rounded,
                    onTap: () => onSearchQuery?.call('instrumental focus synth'),
                  ),
                ];

                if (constraints.maxWidth >= 740) {
                  return Row(
                    children: [
                      Expanded(child: crates[0]),
                      const SizedBox(width: 14),
                      Expanded(child: crates[1]),
                      const SizedBox(width: 14),
                      Expanded(child: crates[2]),
                    ],
                  );
                }

                return Column(
                  children: [
                    crates[0],
                    const SizedBox(height: 10),
                    crates[1],
                    const SizedBox(height: 10),
                    crates[2],
                  ],
                );
              },
            ),

            const SizedBox(height: 36),

            // ── Section 3: User Playlists ─────────────────────────────
            if (playlists.isNotEmpty) ...[
              Text(
                'YOUR PLAYLISTS',
                style: MidnightVelvetTokens.fontSectionTitle.copyWith(
                  fontSize: 13,
                  letterSpacing: 1.1,
                  color: MidnightVelvetTokens.textMuted,
                ),
              ),
              const SizedBox(height: 14),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 280,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                  mainAxisExtent: 78,
                ),
                itemCount: playlists.length,
                itemBuilder: (context, index) {
                  final playlist = playlists[index];
                  return _buildPlaylistCard(context, ref, playlist);
                },
              ),
              const SizedBox(height: 24),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDailyMixCard(
    BuildContext context,
    WidgetRef ref,
    DailyMix mix,
    int index,
  ) {
    final leadTrack = mix.tracks.isNotEmpty ? mix.tracks.first : null;
    final artistLine = mix.tracks.isNotEmpty
        ? mix.tracks.map((t) => t.artist).where((a) => a.isNotEmpty).toSet().take(2).join(', ')
        : mix.subtitle;

    return InkWell(
      onTap: () =>
          ref.read(playerControllerProvider.notifier).playDailyMix(mix),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 172,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: MidnightVelvetTokens.surfaceCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: MidnightVelvetTokens.hairlineRim,
            width: 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: double.infinity,
                  child: leadTrack != null
                      ? MieeArtworkImage(
                          musicItem: leadTrack,
                          fit: BoxFit.cover,
                        )
                      : Container(
                          color: MidnightVelvetTokens.surfaceElevated,
                          child: const Center(
                            child: Icon(
                              Icons.album_rounded,
                              size: 36,
                              color: MidnightVelvetTokens.textMuted,
                            ),
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              mix.title,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: MidnightVelvetTokens.textDisplay,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              '${mix.tracks.length} tracks${artistLine.isNotEmpty ? ' • $artistLine' : ''}',
              style: GoogleFonts.inter(
                fontSize: 11,
                color: MidnightVelvetTokens.textMuted,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCrateTile({
    required String title,
    required String subtitle,
    required String actionLabel,
    required Color color,
    required IconData icon,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: MidnightVelvetTokens.surfaceCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: MidnightVelvetTokens.hairlineRim,
            width: 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: color.withValues(alpha: 0.3),
                  width: 1.0,
                ),
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: MidnightVelvetTokens.textDisplay,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: MidnightVelvetTokens.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              actionLabel,
              style: MidnightVelvetTokens.fontMonoTelemetry.copyWith(
                fontSize: 11,
                color: color,
              ),
            ),
          ],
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
    return InkWell(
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
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: MidnightVelvetTokens.surfaceCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: MidnightVelvetTokens.hairlineRim,
            width: 1.0,
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 48,
                height: 48,
                child: leadTrack != null
                    ? MieeArtworkImage(musicItem: leadTrack, fit: BoxFit.cover)
                    : Container(
                        color: MidnightVelvetTokens.surfaceElevated,
                        child: const Icon(
                          Icons.queue_music_rounded,
                          color: MidnightVelvetTokens.amberChampagne,
                          size: 22,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    playlist.name,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: MidnightVelvetTokens.textDisplay,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${playlist.tracks.length} tracks',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: MidnightVelvetTokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (playlist.tracks.isNotEmpty)
              const Icon(
                Icons.play_arrow_rounded,
                size: 18,
                color: MidnightVelvetTokens.textMuted,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(String message) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: MidnightVelvetTokens.hairlineRim,
          width: 1.0,
        ),
      ),
      child: Center(
        child: Text(
          message,
          style: MidnightVelvetTokens.fontBodyMedium.copyWith(
            color: MidnightVelvetTokens.textMuted,
          ),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
