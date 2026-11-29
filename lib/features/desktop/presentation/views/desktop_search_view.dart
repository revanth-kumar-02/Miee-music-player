import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../../shared/models/music_item.dart';
import '../../../../shared/models/track.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';
import '../../../library/providers/library_providers.dart';
import '../../../media/domain/models.dart';
import '../../../onboarding/data/artist_discovery_repository.dart';
import '../../../onboarding/domain/artist_model.dart';
import '../../../recommendations/data/recommendation_service.dart';
import '../../../recommendations/providers/recommendation_providers.dart';
import '../../../search/domain/online_playlist.dart';
import '../../../search/domain/search_state.dart';
import '../../../search/providers/search_providers.dart';
import '../../../youtube/domain/music_result_classifier.dart';
import '../../../youtube/domain/youtube_model.dart';

/// Midnight Velvet desktop search workspace wired directly to [searchNotifierProvider].
class DesktopSearchView extends ConsumerStatefulWidget {
  final int focusRequestVersion;

  const DesktopSearchView({
    super.key,
    this.focusRequestVersion = 0,
  });

  @override
  ConsumerState<DesktopSearchView> createState() => _DesktopSearchViewState();
}

class _DesktopSearchViewState extends ConsumerState<DesktopSearchView> {
  static const List<String> _filters = [
    'All',
    'Songs',
    'Artists',
    'Albums',
    'Playlists',
  ];

  late final TextEditingController _searchController;
  late final FocusNode _searchFocusNode;
  int? _hoveredSongIndex;

  @override
  void initState() {
    super.initState();
    final initialQuery = ref.read(searchNotifierProvider).query;
    _searchController = TextEditingController(text: initialQuery);
    _searchFocusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant DesktopSearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusRequestVersion != oldWidget.focusRequestVersion) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _searchFocusNode.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    setState(() {});
    ref.read(searchNotifierProvider.notifier).updateQuery(value);
  }

  void _submitSearch(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    ref.read(searchNotifierProvider.notifier).searchNow(trimmed);
  }

  void _applyQuery(String query) {
    _searchController.text = query;
    _searchController.selection = TextSelection.fromPosition(
      TextPosition(offset: query.length),
    );
    setState(() {});
    ref.read(searchNotifierProvider.notifier).searchNow(query);
  }

  void _clearQuery() {
    _searchController.clear();
    setState(() {});
    ref.read(searchNotifierProvider.notifier).updateQuery('');
    _searchFocusNode.requestFocus();
  }

  Track _toTrack(MusicItem item) {
    if (item is YouTubeVideo) return item.toTrack();
    if (item is Track) return item;
    return Track(
      id: item.id,
      title: item.title,
      artist: item.artist,
      imageUrl: item.imageUrl,
      duration: item.duration,
      filePath: item.filePath,
      albumName: item.album,
    );
  }

  void _playItem(MusicItem item, List<MusicItem> queue, int index, String sourceLabel) {
    final isLoadingThis = ref.read(playerControllerProvider.select((s) =>
        s.loadingTrackId != null && isSameTrackId(s.loadingTrackId, item.id)));
    if (isLoadingThis) return;

    if (item is YouTubeVideo) {
      final isApprovedMusic = item.metadataProvider == 'musicbrainz' ||
          item.metadataProvider == 'itunes' ||
          (item.albumName != null && item.albumName!.isNotEmpty) ||
          MusicResultClassifier.isValidIndividualSong(
            item,
            query: _searchController.text,
          ) ||
          MusicResultClassifier.isValidMusicTrack(
            item,
            query: _searchController.text,
          );
      if (!isApprovedMusic) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This video is not a recognized music track.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }

    final track = _toTrack(item);
    final List<MusicItem> normalizedQueue = queue.map<MusicItem>(_toTrack).toList();

    ref.read(playerControllerProvider.notifier).selectTrack(
          track,
          normalizedQueue.isNotEmpty ? normalizedQueue : [track],
          playingFrom: sourceLabel,
        );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<PlaybackState>(playerControllerProvider, (prev, next) {
      if (next.status == PlaybackStatus.error &&
          next.errorMessage != null &&
          next.errorMessage!.isNotEmpty &&
          (prev?.errorMessage != next.errorMessage ||
              prev?.status != PlaybackStatus.error)) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(next.errorMessage!),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    });

    ref.listen<String>(searchNotifierProvider.select((s) => s.query), (prev, next) {
      if (_searchController.text != next && !_searchFocusNode.hasFocus) {
        _searchController.text = next;
        _searchController.selection = TextSelection.fromPosition(
          TextPosition(offset: next.length),
        );
      }
    });

    final searchState = ref.watch(searchNotifierProvider);
    final favorites = ref.watch(favoritesProvider);
    final recs = ref.watch(recommendationSectionsProvider).valueOrNull;
    final pbState = ref.watch(playerControllerProvider);

    final activeQuery = _searchController.text.isNotEmpty
        ? _searchController.text
        : searchState.query;
    final hasQuery = activeQuery.trim().isNotEmpty;

    return Container(
      color: MidnightVelvetTokens.canvasBase,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSearchHeader(searchState, activeQuery),
          if (searchState.isLoading)
            const LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: MidnightVelvetTokens.amberChampagne,
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(32, 20, 32, 120),
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (searchState.errorMessage != null &&
                      searchState.errorMessage!.isNotEmpty)
                    _buildErrorBanner(searchState.errorMessage!, activeQuery),
                  if (!hasQuery) ...[
                    _buildEmptyExplore(searchState, recs, favorites, pbState),
                  ] else ...[
                    if (_searchFocusNode.hasFocus &&
                        searchState.liveSuggestions.isNotEmpty &&
                        searchState.isEmpty)
                      _buildSuggestionsPanel(searchState.liveSuggestions),
                    _buildResultsBody(searchState, favorites, pbState),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchHeader(SearchState searchState, String activeQuery) {
    return Container(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 16),
      decoration: const BoxDecoration(
        color: MidnightVelvetTokens.surfaceLayer1,
        border: Border(
          bottom: BorderSide(color: MidnightVelvetTokens.hairlineRim),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SEARCH STUDIO',
                      style: MidnightVelvetTokens.fontLabelSmall.copyWith(
                        letterSpacing: 1.4,
                        color: MidnightVelvetTokens.amberChampagne,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Find Songs, Artists & Local Cuts',
                      style: MidnightVelvetTokens.fontDisplayMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: MidnightVelvetTokens.surfaceCard,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: MidnightVelvetTokens.hairlineRim),
                ),
                child: Text(
                  'Ctrl + K',
                  style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
                    fontSize: 11,
                    color: MidnightVelvetTokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            height: 46,
            decoration: BoxDecoration(
              color: MidnightVelvetTokens.canvasBase,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _searchFocusNode.hasFocus
                    ? MidnightVelvetTokens.amberChampagne.withValues(alpha: 0.7)
                    : MidnightVelvetTokens.hairlineRimHighlight,
              ),
            ),
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              autofocus: true,
              style: GoogleFonts.inter(
                fontSize: 14,
                color: MidnightVelvetTokens.textDisplay,
              ),
              cursorColor: MidnightVelvetTokens.amberChampagne,
              textInputAction: TextInputAction.search,
              onChanged: _onQueryChanged,
              onSubmitted: _submitSearch,
              decoration: InputDecoration(
                hintText: 'Search tracks, artists, albums, playlists...',
                hintStyle: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: MidnightVelvetTokens.textMuted,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: MidnightVelvetTokens.textSecondary,
                ),
                suffixIcon: activeQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear search',
                        onPressed: _clearQuery,
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: MidnightVelvetTokens.textSecondary,
                        ),
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _filters.map((filter) {
              final selected = searchState.activeFilter == filter;
              return InkWell(
                onTap: () => ref.read(searchNotifierProvider.notifier).setFilter(filter),
                borderRadius: BorderRadius.circular(16),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: selected
                        ? MidnightVelvetTokens.amberChampagne.withValues(alpha: 0.20)
                        : MidnightVelvetTokens.surfaceCard,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: selected
                          ? MidnightVelvetTokens.amberChampagne
                          : MidnightVelvetTokens.hairlineRim,
                    ),
                  ),
                  child: Text(
                    filter,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected
                          ? MidnightVelvetTokens.amberChampagne
                          : MidnightVelvetTokens.textSecondary,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String message, String query) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.primaryEmber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: MidnightVelvetTokens.primaryEmber.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: MidnightVelvetTokens.primaryEmber,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: MidnightVelvetTokens.fontBodyMedium.copyWith(
                fontSize: 12.5,
                color: MidnightVelvetTokens.textDisplay,
              ),
            ),
          ),
          TextButton(
            onPressed: () => _submitSearch(query),
            child: Text(
              'Retry',
              style: GoogleFonts.inter(
                color: MidnightVelvetTokens.amberChampagne,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestionsPanel(List<MusicSuggestion> suggestions) {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MidnightVelvetTokens.hairlineRim),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Text(
              'LIVE SUGGESTIONS',
              style: MidnightVelvetTokens.fontLabelSmall,
            ),
          ),
          ...suggestions.take(6).map((s) {
            return ListTile(
              dense: true,
              leading: Icon(
                switch (s.type) {
                  SuggestionType.artist => Icons.person_outline_rounded,
                  SuggestionType.album => Icons.album_outlined,
                  SuggestionType.playlist => Icons.queue_music_rounded,
                  _ => Icons.search_rounded,
                },
                size: 18,
                color: MidnightVelvetTokens.amberChampagne,
              ),
              title: Text(
                s.title,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: MidnightVelvetTokens.textDisplay,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                s.typeLabel,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: MidnightVelvetTokens.textSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                if (s.type == SuggestionType.song && s.entity is MusicItem) {
                  final item = s.entity as MusicItem;
                  _playItem(item, [item], 0, 'Search');
                } else {
                  _applyQuery(s.title);
                }
              },
            );
          }),
        ],
      ),
    );
  }

  Widget _buildEmptyExplore(
    SearchState searchState,
    RecommendationSections? recs,
    List<Track> favorites,
    PlaybackState pbState,
  ) {
    final recent = searchState.recentSearches;
    final recommended = <MusicItem>[
      if (recs != null) ...recs.popularTracks,
      if (recs != null) ...recs.trendingTracks,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (recent.isNotEmpty) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Recent Searches', style: MidnightVelvetTokens.fontSectionTitle),
              TextButton(
                onPressed: () =>
                    ref.read(searchNotifierProvider.notifier).clearHistory(),
                child: Text(
                  'Clear all',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: MidnightVelvetTokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: recent.map((query) {
              return Container(
                decoration: BoxDecoration(
                  color: MidnightVelvetTokens.surfaceCard,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: MidnightVelvetTokens.hairlineRim),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () => _applyQuery(query),
                      borderRadius: const BorderRadius.horizontal(
                        left: Radius.circular(18),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.history_rounded,
                              size: 14,
                              color: MidnightVelvetTokens.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              query,
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: MidnightVelvetTokens.textDisplay,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () => ref
                          .read(searchNotifierProvider.notifier)
                          .removeHistory(query),
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(18),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.fromLTRB(4, 7, 10, 7),
                        child: Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: MidnightVelvetTokens.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 28),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(20),
            margin: const EdgeInsets.only(bottom: 24),
            decoration: MidnightVelvetTokens.glassPanel(radius: 14),
            child: Row(
              children: [
                const Icon(
                  Icons.manage_search_rounded,
                  size: 28,
                  color: MidnightVelvetTokens.amberChampagne,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Search Local & Streaming Catalogs',
                        style: MidnightVelvetTokens.fontSectionTitle.copyWith(fontSize: 15),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Type a song title, composer, album, or playlist above and press Enter.',
                        style: MidnightVelvetTokens.fontBodyMedium.copyWith(fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (recommended.isNotEmpty) ...[
          Text('Trending Tracks', style: MidnightVelvetTokens.fontSectionTitle),
          const SizedBox(height: 12),
          _buildSongList(
            recommended.take(10).toList(),
            favorites,
            pbState,
            'Trending Search',
          ),
        ],
      ],
    );
  }

  Widget _buildResultsBody(
    SearchState state,
    List<Track> favorites,
    PlaybackState pbState,
  ) {
    final filter = state.activeFilter;
    final showSongs = filter == 'All' || filter == 'Songs';
    final showArtists = filter == 'All' || filter == 'Artists';
    final showAlbums = filter == 'All' || filter == 'Albums';
    final showPlaylists = filter == 'All' || filter == 'Playlists';

    final songs = <MusicItem>[...state.localSongs, ...state.youtubeResults];

    if (!state.isLoading && state.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(32),
        decoration: MidnightVelvetTokens.glassPanel(radius: 14),
        child: Column(
          children: [
            const Icon(
              Icons.search_off_rounded,
              size: 42,
              color: MidnightVelvetTokens.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              'No results for "${state.query}"',
              style: MidnightVelvetTokens.fontSectionTitle,
            ),
            const SizedBox(height: 6),
            Text(
              'Try checking spelling or searching with artist or film name.',
              style: MidnightVelvetTokens.fontBodyMedium.copyWith(fontSize: 13),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showSongs && songs.isNotEmpty) ...[
          _buildSectionTitle('Songs', songs.length),
          const SizedBox(height: 10),
          _buildSongList(songs, favorites, pbState, 'Search: ${state.query}'),
          const SizedBox(height: 26),
        ],
        if (showArtists && (state.localArtists.isNotEmpty || state.onlineArtists.isNotEmpty)) ...[
          _buildSectionTitle(
            'Artists',
            state.localArtists.length + state.onlineArtists.length,
          ),
          const SizedBox(height: 12),
          _buildArtistsGrid(state.onlineArtists, state.localArtists),
          const SizedBox(height: 26),
        ],
        if (showAlbums && (state.localAlbums.isNotEmpty || state.onlineAlbums.isNotEmpty)) ...[
          _buildSectionTitle(
            'Albums',
            state.localAlbums.length + state.onlineAlbums.length,
          ),
          const SizedBox(height: 12),
          _buildAlbumsGrid(state.onlineAlbums, state.localAlbums),
          const SizedBox(height: 26),
        ],
        if (showPlaylists &&
            (state.localPlaylists.isNotEmpty || state.onlinePlaylists.isNotEmpty)) ...[
          _buildSectionTitle(
            'Playlists',
            state.localPlaylists.length + state.onlinePlaylists.length,
          ),
          const SizedBox(height: 12),
          _buildPlaylistsGrid(state.onlinePlaylists, state.localPlaylists),
        ],
      ],
    );
  }

  Widget _buildSectionTitle(String title, int count) {
    return Row(
      children: [
        Text(title, style: MidnightVelvetTokens.fontSectionTitle),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: MidnightVelvetTokens.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            '$count',
            style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
              fontSize: 10.5,
              color: MidnightVelvetTokens.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSongList(
    List<MusicItem> songs,
    List<Track> favorites,
    PlaybackState pbState,
    String playingFrom,
  ) {
    return Column(
      children: List.generate(songs.length, (index) {
        final item = songs[index];
        final isActive = pbState.currentTrack != null &&
            isSameTrackId(pbState.currentTrack!.id, item.id);
        final isLoading = pbState.loadingTrackId != null &&
            isSameTrackId(pbState.loadingTrackId, item.id);
        final isFav = favorites.any((f) => isSameTrackId(f.id, item.id));
        final isHovered = _hoveredSongIndex == index;
        final trackObj = _toTrack(item);

        return MouseRegion(
          onEnter: (_) => setState(() => _hoveredSongIndex = index),
          onExit: (_) => setState(() {
            if (_hoveredSongIndex == index) _hoveredSongIndex = null;
          }),
          child: InkWell(
            onTap: () => _playItem(item, songs, index, playingFrom),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isActive
                    ? MidnightVelvetTokens.primaryEmber.withValues(alpha: 0.12)
                    : isHovered
                        ? MidnightVelvetTokens.surfaceCardHover
                        : MidnightVelvetTokens.surfaceCard,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isActive
                      ? MidnightVelvetTokens.primaryEmber.withValues(alpha: 0.35)
                      : MidnightVelvetTokens.hairlineRim,
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: isLoading
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: MidnightVelvetTokens.amberChampagne,
                            ),
                          )
                        : Text(
                            '${index + 1}'.padLeft(2, '0'),
                            style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
                              fontSize: 11,
                              color: isActive
                                  ? MidnightVelvetTokens.amberChampagne
                                  : MidnightVelvetTokens.textMuted,
                            ),
                          ),
                  ),
                  const SizedBox(width: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: MieeArtworkImage(
                      musicItem: item,
                      width: 42,
                      height: 42,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.displayTitle,
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: isActive
                                ? MidnightVelvetTokens.amberChampagne
                                : MidnightVelvetTokens.textDisplay,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.artist,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: MidnightVelvetTokens.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: MidnightVelvetTokens.canvasBase,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: MidnightVelvetTokens.hairlineRim),
                    ),
                    child: Text(
                      item.isYoutube ? 'STREAM' : 'LOCAL',
                      style: MidnightVelvetTokens.fontMonoTelemetry.copyWith(
                        fontSize: 9.5,
                        color: item.isYoutube
                            ? MidnightVelvetTokens.amberChampagne
                            : MidnightVelvetTokens.emeraldStream,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 48,
                    child: Text(
                      item.duration.isNotEmpty ? item.duration : '--:--',
                      style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
                        fontSize: 11.5,
                        color: MidnightVelvetTokens.textMuted,
                      ),
                      textAlign: TextAlign.right,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: isFav ? 'Remove from Favorites' : 'Add to Favorites',
                    icon: Icon(
                      isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      size: 18,
                      color: isFav
                          ? MidnightVelvetTokens.primaryEmber
                          : MidnightVelvetTokens.textMuted,
                    ),
                    onPressed: () {
                      final favNotifier = ref.read(favoritesProvider.notifier);
                      if (isFav) {
                        favNotifier.removeFavorite(item.id);
                      } else {
                        favNotifier.addFavorite(trackObj);
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Add to Queue',
                    icon: const Icon(
                      Icons.playlist_add_rounded,
                      size: 19,
                      color: MidnightVelvetTokens.textSecondary,
                    ),
                    onPressed: () {
                      ref.read(playerControllerProvider.notifier).addTrackToQueue(trackObj);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Added "${item.displayTitle}" to queue'),
                          duration: const Duration(seconds: 2),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildArtistsGrid(
    List<ArtistModel> onlineArtists,
    List<MediaArtist> localArtists,
  ) {
    final cards = <Widget>[];
    for (final artist in onlineArtists.take(8)) {
      cards.add(_buildEntityCard(
        title: artist.name,
        subtitle: 'Artist',
        imageUrl: artist.hasValidImage ? artist.imageUrl : null,
        isCircular: true,
        onTap: () => context.push('/artist/${artist.id}', extra: artist),
      ));
    }
    for (final artist in localArtists.take(6)) {
      cards.add(_buildEntityCard(
        title: artist.name,
        subtitle: '${artist.trackCount} local tracks',
        imagePath: artist.artworkPath,
        isCircular: true,
        onTap: () => context.push('/artist/${artist.id}', extra: artist),
      ));
    }
    return Wrap(spacing: 14, runSpacing: 14, children: cards);
  }

  Widget _buildAlbumsGrid(
    List<ArtistAlbum> onlineAlbums,
    List<MediaAlbum> localAlbums,
  ) {
    final cards = <Widget>[];
    for (final album in onlineAlbums.take(8)) {
      cards.add(_buildEntityCard(
        title: album.title,
        subtitle: album.artistName.isNotEmpty ? album.artistName : 'Album',
        imageUrl: album.coverUrl.isNotEmpty ? album.coverUrl : null,
        onTap: () => _applyQuery('${album.artistName} ${album.title}'.trim()),
      ));
    }
    for (final album in localAlbums.take(6)) {
      cards.add(_buildEntityCard(
        title: album.title,
        subtitle: album.artist,
        imagePath: album.artworkPath,
        onTap: () => context.push('/album/${album.id}'),
      ));
    }
    return Wrap(spacing: 14, runSpacing: 14, children: cards);
  }

  Widget _buildPlaylistsGrid(
    List<OnlinePlaylist> onlinePlaylists,
    List<MediaPlaylist> localPlaylists,
  ) {
    final cards = <Widget>[];
    for (final playlist in onlinePlaylists.take(8)) {
      cards.add(_buildEntityCard(
        title: playlist.title,
        subtitle: '${playlist.trackCount} tracks',
        imageUrl: playlist.thumbnailUrl.isNotEmpty ? playlist.thumbnailUrl : null,
        onTap: () => context.push('/online-playlist/${playlist.id}', extra: playlist),
      ));
    }
    for (final playlist in localPlaylists.take(6)) {
      cards.add(_buildEntityCard(
        title: playlist.name,
        subtitle: '${playlist.trackCount} tracks',
        onTap: () => context.push('/playlist/${playlist.id}'),
      ));
    }
    return Wrap(spacing: 14, runSpacing: 14, children: cards);
  }

  Widget _buildEntityCard({
    required String title,
    required String subtitle,
    String? imageUrl,
    String? imagePath,
    bool isCircular = false,
    required VoidCallback onTap,
  }) {
    final Widget artwork;
    if (imageUrl != null && imageUrl.isNotEmpty) {
      artwork = Image.network(
        imageUrl,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _fallbackGlyph(title),
      );
    } else if (imagePath != null && imagePath.isNotEmpty && File(imagePath).existsSync()) {
      artwork = Image.file(
        File(imagePath),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _fallbackGlyph(title),
      );
    } else {
      artwork = _fallbackGlyph(title);
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 154,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: MidnightVelvetTokens.surfaceCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: MidnightVelvetTokens.hairlineRim),
        ),
        child: Column(
          crossAxisAlignment: isCircular ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(isCircular ? 60 : 8),
              child: SizedBox(width: 96, height: 96, child: artwork),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: MidnightVelvetTokens.textDisplay,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: GoogleFonts.inter(
                fontSize: 11,
                color: MidnightVelvetTokens.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _fallbackGlyph(String title) {
    final initial = title.trim().isNotEmpty ? title.trim()[0].toUpperCase() : 'M';
    return Container(
      color: MidnightVelvetTokens.surfaceElevated,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: GoogleFonts.inter(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: MidnightVelvetTokens.amberChampagne,
        ),
      ),
    );
  }
}
