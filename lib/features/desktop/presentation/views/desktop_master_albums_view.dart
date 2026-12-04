import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../../features/media/providers/media_providers.dart';
import '../widgets/desktop_components.dart';

/// Desktop Albums view showing discovered local albums in a 1:1 grid.
class DesktopMasterAlbumsView extends ConsumerStatefulWidget {
  const DesktopMasterAlbumsView({super.key});

  @override
  ConsumerState<DesktopMasterAlbumsView> createState() =>
      _DesktopMasterAlbumsViewState();
}

class _DesktopMasterAlbumsViewState
    extends ConsumerState<DesktopMasterAlbumsView> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final albums = ref.watch(albumsProvider);
    final songs = ref.watch(songsProvider);
    final currentTrack =
        ref.watch(playerControllerProvider.select((s) => s.currentTrack));
    final isPlaying = ref.watch(playerControllerProvider
        .select((s) => s.status == PlaybackStatus.playing));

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
                title: 'Albums',
                subtitle:
                    '${albums.length} ${albums.length == 1 ? 'album' : 'albums'} in your local library',
              ),
              const SizedBox(height: 24),
              if (albums.isEmpty)
                const DesktopStateBox(
                  icon: Icons.album_outlined,
                  title: 'No albums yet',
                  subtitle:
                      'Add a music folder in Your Library to discover local albums.',
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 20,
                    childAspectRatio: 0.74,
                  ),
                  itemCount: albums.length,
                  itemBuilder: (context, index) {
                    final album = albums[index];
                    final albumSongs = songs
                        .where((s) =>
                            s.album.trim().toLowerCase() ==
                            album.title.trim().toLowerCase())
                        .toList();
                    final isActive = currentTrack != null &&
                        albumSongs.any(
                            (s) => isSameTrackId(currentTrack.id, s.id));

                    return DesktopArtworkCard(
                      item: albumSongs.firstOrNull,
                      imageUrl: album.artworkPath.isNotEmpty
                          ? album.artworkPath
                          : null,
                      title: album.title,
                      subtitle:
                          '${album.artist} · ${album.trackCount} ${album.trackCount == 1 ? 'track' : 'tracks'}',
                      isActive: isActive,
                      isPlaying: isActive && isPlaying,
                      onTap: albumSongs.isEmpty
                          ? null
                          : () {
                              ref
                                  .read(playerControllerProvider.notifier)
                                  .setQueue(
                                    albumSongs,
                                    startIndex: 0,
                                    playingFrom: 'Album: ${album.title}',
                                  );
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
