import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../library/providers/library_providers.dart';
import '../widgets/desktop_components.dart';

/// Desktop Favorites view displaying saved tracks with Midnight Velvet tokens.
class DesktopHeavyRotationView extends ConsumerStatefulWidget {
  const DesktopHeavyRotationView({super.key});

  @override
  ConsumerState<DesktopHeavyRotationView> createState() =>
      _DesktopHeavyRotationViewState();
}

class _DesktopHeavyRotationViewState
    extends ConsumerState<DesktopHeavyRotationView> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(favoritesProvider);
    final playbackState = ref.watch(playerControllerProvider);
    final currentTrack = playbackState.currentTrack;
    final isPlaying = playbackState.status == PlaybackStatus.playing;
    final loadingTrackId = playbackState.loadingTrackId;
    final controller = ref.read(playerControllerProvider.notifier);

    return ColoredBox(
      color: MidnightVelvetTokens.canvasBase,
      child: Scrollbar(
        controller: _scrollController,
        child: SingleChildScrollView(
          controller: _scrollController,
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DesktopPageHeader(
                title: 'Favorites',
                subtitle:
                    '${favorites.length} ${favorites.length == 1 ? 'saved track' : 'saved tracks'}',
                actions: [
                  if (favorites.isNotEmpty)
                    ElevatedButton.icon(
                      onPressed: () {
                        controller.setQueue(
                          favorites,
                          startIndex: 0,
                          playingFrom: 'Favorites',
                        );
                      },
                      icon: const Icon(
                        Icons.play_arrow_rounded,
                        color: MidnightVelvetTokens.onAccent,
                        size: 18,
                      ),
                      label: Text(
                        'Play All',
                        style: MidnightVelvetTokens.cardTitle.copyWith(
                          color: MidnightVelvetTokens.onAccent,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: MidnightVelvetTokens.velvetCrimson,
                        foregroundColor: MidnightVelvetTokens.onAccent,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            MidnightVelvetTokens.radiusSm,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              if (favorites.isEmpty)
                const DesktopStateBox(
                  icon: Icons.favorite_border_rounded,
                  title: 'No favorite tracks yet',
                  subtitle:
                      'Click the heart icon on any track to save it to Favorites.',
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: favorites.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                  itemBuilder: (context, index) {
                    final track = favorites[index];
                    final isCurrent = isSameTrackId(currentTrack?.id, track.id);
                    final isLoading = loadingTrackId != null &&
                        isSameTrackId(loadingTrackId, track.id);

                    return DesktopTrackRow(
                      index: index + 1,
                      track: track,
                      isActive: isCurrent,
                      isPlaying: isCurrent && isPlaying,
                      isLoading: isLoading,
                      isFavorited: true,
                      onTap: isLoading
                          ? null
                          : () {
                              controller.setQueue(
                                favorites,
                                startIndex: index,
                                playingFrom: 'Favorites',
                              );
                            },
                      onFavoriteTap: () {
                        ref
                            .read(favoritesProvider.notifier)
                            .removeFavorite(track.id);
                      },
                      onAddToQueueTap: () {
                        controller.addTrackToQueue(track);
                      },
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
