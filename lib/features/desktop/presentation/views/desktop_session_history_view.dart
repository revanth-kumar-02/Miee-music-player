import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../library/providers/library_providers.dart';
import '../widgets/desktop_components.dart';

/// Desktop Listening History view showing recently played tracks with Midnight Velvet tokens.
class DesktopSessionHistoryView extends ConsumerStatefulWidget {
  const DesktopSessionHistoryView({super.key});

  @override
  ConsumerState<DesktopSessionHistoryView> createState() =>
      _DesktopSessionHistoryViewState();
}

class _DesktopSessionHistoryViewState
    extends ConsumerState<DesktopSessionHistoryView> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final historyAsync = ref.watch(recentlyPlayedProvider);
    final history = historyAsync.valueOrNull ?? [];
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
                title: 'Listening History',
                subtitle:
                    '${history.length} ${history.length == 1 ? 'recently played track' : 'recently played tracks'}',
              ),
              const SizedBox(height: 24),
              if (historyAsync.isLoading && history.isEmpty)
                const DesktopStateBox(
                  isLoading: true,
                  title: 'Loading listening history...',
                )
              else if (historyAsync.hasError && history.isEmpty)
                const DesktopStateBox(
                  isError: true,
                  icon: Icons.error_outline_rounded,
                  title: 'Unable to load listening history',
                  subtitle: 'Please try again shortly.',
                )
              else if (history.isEmpty)
                const DesktopStateBox(
                  icon: Icons.history_rounded,
                  title: 'No listening history yet',
                  subtitle: 'Tracks you play will appear here.',
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: history.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                  itemBuilder: (context, index) {
                    final entry = history[index];
                    final track = entry.track.toTrack();
                    final isCurrent = isSameTrackId(currentTrack?.id, track.id);
                    final isLoading = loadingTrackId != null &&
                        isSameTrackId(loadingTrackId, track.id);
                    final isFav =
                        favorites.any((f) => isSameTrackId(f.id, track.id));
                    final albumLabel = (track.albumName != null &&
                            track.albumName!.trim().isNotEmpty)
                        ? track.albumName!
                        : (track.isYoutube ? 'Online Stream' : 'Local Track');

                    return DesktopTrackRow(
                      index: index + 1,
                      track: track,
                      isActive: isCurrent,
                      isPlaying: isCurrent && isPlaying,
                      isLoading: isLoading,
                      isFavorited: isFav,
                      albumOverride: albumLabel,
                      onTap: isLoading
                          ? null
                          : () {
                              controller.setQueue(
                                [track],
                                startIndex: 0,
                                playingFrom: 'Listening History',
                              );
                            },
                      onFavoriteTap: () {
                        final favNotifier =
                            ref.read(favoritesProvider.notifier);
                        if (isFav) {
                          favNotifier.removeFavorite(track.id);
                        } else {
                          favNotifier.addFavorite(track);
                        }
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
