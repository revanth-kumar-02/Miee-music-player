import 'package:Miee/core/storage/adapters/history_entry.dart';
import 'package:Miee/core/storage/adapters/track_hive_model.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/playlists/domain/playlist_model.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/daily_mix.dart';
import 'package:Miee/features/search/domain/online_playlist.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';

/// Deterministic offline fixtures for Miee Midnight Velvet E2E tests.
abstract class TestFixtures {
  static const List<MediaSong> sampleLocalSongs = <MediaSong>[
    MediaSong(
      id: 'local_1',
      title: 'Midnight Velvet Prelude',
      artist: 'Velvet Ensemble',
      album: 'Nocturne Sessions',
      duration: '3:20',
      durationMs: 200000,
      filePath: r'C:\Music\Nocturne\01_midnight_velvet_prelude.flac',
      artworkPath: '',
    ),
    MediaSong(
      id: 'local_2',
      title: 'Obsidian Echo',
      artist: 'Kaveri Quartet',
      album: 'Nocturne Sessions',
      duration: '4:05',
      durationMs: 245000,
      filePath: r'C:\Music\Nocturne\02_obsidian_echo.mp3',
      artworkPath: '',
    ),
    MediaSong(
      id: 'local_3',
      title: 'Amber Turntable',
      artist: 'Miee Collective',
      album: 'Analog Tape',
      duration: '2:58',
      durationMs: 178000,
      filePath: r'C:\Music\Analog\03_amber_turntable.m4a',
      artworkPath: '',
    ),
    MediaSong(
      id: 'local_4',
      title: 'Warm Champagne Waltz',
      artist: 'Velvet Ensemble',
      album: 'Analog Tape',
      duration: '5:12',
      durationMs: 312000,
      filePath: r'C:\Music\Analog\04_warm_champagne_waltz.wav',
      artworkPath: '',
    ),
  ];

  static List<MediaSong> generateLongLocalSongs({int count = 24}) {
    return List<MediaSong>.generate(count, (int i) {
      final idx = i + 1;
      final padded = idx.toString().padLeft(2, '0');
      final ext = switch (i % 4) {
        0 => 'flac',
        1 => 'mp3',
        2 => 'm4a',
        _ => 'wav',
      };
      return MediaSong(
        id: 'local_long_$idx',
        title: 'Archive Track $padded',
        artist: i.isEven ? 'Velvet Ensemble' : 'Kaveri Quartet',
        album: i < 12 ? 'Nocturne Sessions' : 'Analog Tape',
        duration: '3:${(10 + (i % 45)).toString().padLeft(2, '0')}',
        durationMs: (190 + (i % 45)) * 1000,
        filePath: 'C:\\Music\\Archive\\track_$idx.$ext',
        artworkPath: '',
      );
    });
  }

  static const List<MediaAlbum> sampleAlbums = <MediaAlbum>[
    MediaAlbum(
      id: 'alb_1',
      title: 'Nocturne Sessions',
      artist: 'Velvet Ensemble',
      trackCount: 2,
      artworkPath: '',
    ),
    MediaAlbum(
      id: 'alb_2',
      title: 'Analog Tape',
      artist: 'Miee Collective',
      trackCount: 2,
      artworkPath: '',
    ),
  ];

  static const List<MediaArtist> sampleMediaArtists = <MediaArtist>[
    MediaArtist(
      id: 'art_1',
      name: 'Velvet Ensemble',
      trackCount: 2,
      albumCount: 1,
    ),
    MediaArtist(
      id: 'art_2',
      name: 'Kaveri Quartet',
      trackCount: 1,
      albumCount: 1,
    ),
    MediaArtist(
      id: 'art_3',
      name: 'Miee Collective',
      trackCount: 1,
      albumCount: 1,
    ),
  ];

  static const List<MediaFolder> sampleFolders = <MediaFolder>[
    MediaFolder(
      name: 'Nocturne',
      path: r'C:\Music\Nocturne',
      trackCount: 2,
    ),
    MediaFolder(
      name: 'Analog',
      path: r'C:\Music\Analog',
      trackCount: 2,
    ),
  ];

  static const List<Track> sampleOnlineTracks = <Track>[
    Track(
      id: 'youtube_dQw4w9WgXcQ',
      title: 'Midnight Echo',
      artist: 'Velvet Ensemble',
      imageUrl: 'https://example.com/art1.png',
      duration: '3:20',
      filePath: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      albumName: 'Garnet Tapes',
      sourceProvider: 'youtube',
      sourceId: 'dQw4w9WgXcQ',
      metadataProvider: 'itunes',
    ),
    Track(
      id: 'youtube_kJQP7kiw5Fk',
      title: 'Garnet Horizon',
      artist: 'A. R. Rahman',
      imageUrl: 'https://example.com/art2.png',
      duration: '4:10',
      filePath: 'https://www.youtube.com/watch?v=kJQP7kiw5Fk',
      albumName: 'Velvet Nights',
      sourceProvider: 'youtube',
      sourceId: 'kJQP7kiw5Fk',
      metadataProvider: 'itunes',
    ),
    Track(
      id: 'youtube_JGwWNGJdvx8',
      title: 'Silent Vinyl',
      artist: 'Anirudh Ravichander',
      imageUrl: 'https://example.com/art3.png',
      duration: '3:45',
      filePath: 'https://www.youtube.com/watch?v=JGwWNGJdvx8',
      sourceProvider: 'youtube',
      sourceId: 'JGwWNGJdvx8',
      metadataProvider: 'itunes',
    ),
  ];

  static const List<YouTubeVideo> sampleYouTubeVideos = <YouTubeVideo>[
    YouTubeVideo(
      id: 'dQw4w9WgXcQ',
      title: 'Midnight Echo',
      channelTitle: 'Velvet Ensemble',
      thumbnailUrl: 'https://example.com/art1.png',
      duration: '3:20',
      viewCount: '1.2M views',
      canonicalTitle: 'Midnight Echo',
      canonicalArtist: 'Velvet Ensemble',
      albumName: 'Garnet Tapes',
      highResArtworkUrl: 'https://example.com/art1.png',
      metadataProvider: 'itunes',
    ),
    YouTubeVideo(
      id: 'kJQP7kiw5Fk',
      title: 'Garnet Horizon',
      channelTitle: 'A. R. Rahman',
      thumbnailUrl: 'https://example.com/art2.png',
      duration: '4:10',
      viewCount: '890K views',
      canonicalTitle: 'Garnet Horizon',
      canonicalArtist: 'A. R. Rahman',
      albumName: 'Velvet Nights',
      highResArtworkUrl: 'https://example.com/art2.png',
      metadataProvider: 'itunes',
    ),
    YouTubeVideo(
      id: 'JGwWNGJdvx8',
      title: 'Silent Vinyl',
      channelTitle: 'Anirudh Ravichander',
      thumbnailUrl: 'https://example.com/art3.png',
      duration: '3:45',
      viewCount: '420K views',
      canonicalTitle: 'Silent Vinyl',
      canonicalArtist: 'Anirudh Ravichander',
      albumName: 'Studio Archive',
      highResArtworkUrl: 'https://example.com/art3.png',
      metadataProvider: 'itunes',
    ),
  ];

  static const List<ArtistModel> sampleOnlineArtists = <ArtistModel>[
    ArtistModel(
      id: 'art_1',
      name: 'Velvet Ensemble',
      imageUrl: 'https://example.com/artist1.png',
      fanCount: 125000,
      genres: <String>['Jazz', 'Ambient'],
      languages: <String>['English'],
      bio: 'Archival chamber ensemble.',
    ),
    ArtistModel(
      id: '491',
      name: 'A. R. Rahman',
      imageUrl: 'https://example.com/artist2.png',
      fanCount: 284432,
      genres: <String>['Soundtrack'],
      languages: <String>['Tamil', 'Hindi', 'English'],
      bio: 'Composer and producer.',
    ),
    ArtistModel(
      id: '1516162',
      name: 'Anirudh Ravichander',
      imageUrl: 'https://example.com/artist3.png',
      fanCount: 53583,
      genres: <String>['Soundtrack'],
      languages: <String>['Tamil', 'Hindi'],
      bio: 'Contemporary soundtrack composer.',
    ),
    ArtistModel(
      id: '3830821',
      name: 'Arijit Singh',
      imageUrl: 'https://example.com/artist4.png',
      fanCount: 233394,
      genres: <String>['Acoustic'],
      languages: <String>['Hindi'],
      bio: 'Playback vocalist.',
    ),
  ];

  static const List<ArtistAlbum> sampleArtistAlbums = <ArtistAlbum>[
    ArtistAlbum(
      id: 'alb_1',
      title: 'Nocturne Sessions',
      coverUrl: 'https://example.com/alb1.png',
      releaseDate: '2024-05-12',
      trackCount: 8,
      artistName: 'Velvet Ensemble',
    ),
    ArtistAlbum(
      id: 'alb_online_2',
      title: 'Garnet Tapes',
      coverUrl: 'https://example.com/alb2.png',
      releaseDate: '2025-01-18',
      trackCount: 10,
      artistName: 'Velvet Ensemble',
    ),
  ];

  static const List<OnlinePlaylist> sampleOnlinePlaylists = <OnlinePlaylist>[
    OnlinePlaylist(
      id: 'op_1',
      title: 'Late Night Velvet Selection',
      author: 'Miee Editorial',
      thumbnailUrl: 'https://example.com/pl1.png',
      trackCount: 12,
    ),
  ];

  static List<PlaylistModel> get samplePlaylists => <PlaylistModel>[
        PlaylistModel(
          id: 'pl_1',
          name: 'Evening Pressings',
          tracks: <Track>[sampleOnlineTracks.first, sampleOnlineTracks[1]],
          createdAt: DateTime(2026, 1, 10),
          lastModified: DateTime(2026, 11, 20),
          description: 'Warm analog evening tracks',
        ),
        PlaylistModel(
          id: 'pl_2',
          name: 'Studio Focus',
          tracks: <Track>[sampleOnlineTracks[2]],
          createdAt: DateTime(2026, 2, 14),
          lastModified: DateTime(2026, 11, 22),
          description: 'Instrumental deep focus',
        ),
      ];

  static List<HistoryEntry> get sampleHistoryEntries => <HistoryEntry>[
        HistoryEntry(
          track: TrackHiveModel.fromTrack(sampleOnlineTracks[0]),
          playedAt: DateTime(2026, 11, 30, 10, 0),
        ),
        HistoryEntry(
          track: TrackHiveModel.fromTrack(
            sampleOnlineTracks[2].copyWith(albumName: ''),
          ),
          playedAt: DateTime(2026, 11, 30, 9, 30),
        ),
      ];

  static List<ListeningEvent> get sampleListeningEvents => <ListeningEvent>[
        ListeningEvent(
          id: 'ev_1',
          trackId: sampleOnlineTracks[0].id,
          title: sampleOnlineTracks[0].title,
          artist: sampleOnlineTracks[0].artist,
          source: 'youtube',
          timestamp: DateTime(2026, 11, 30, 10, 0),
          durationSec: 200,
          listenedSec: 185,
          completionRatio: 0.92,
        ),
      ];

  static DailyMixSnapshot get sampleDailyMixSnapshot => DailyMixSnapshot(
        userId: 'user_1',
        localDate: '2026-11-30',
        generatedAt: DateTime(2026, 11, 30, 8, 0),
        mixes: <DailyMix>[
          DailyMix(
            id: 'mix_1',
            title: 'Midnight Velvet Mix 1',
            subtitle: 'Velvet Ensemble, A. R. Rahman',
            tracks: <Track>[sampleOnlineTracks[0], sampleOnlineTracks[1]],
            coverImageUrl: 'https://example.com/mix1.png',
          ),
          DailyMix(
            id: 'mix_2',
            title: 'Nocturne Mix 2',
            subtitle: 'Anirudh Ravichander, Kaveri Quartet',
            tracks: <Track>[sampleOnlineTracks[2]],
            coverImageUrl: 'https://example.com/mix2.png',
          ),
        ],
      );

  static RecommendationSections get sampleRecommendations =>
      RecommendationSections(
        favoriteArtists: sampleOnlineArtists.take(2).map((a) => a.toSummary()).toList(),
        fromYourArtists: sampleOnlineTracks,
        relatedArtists: sampleOnlineArtists,
        popularTracks: sampleOnlineTracks,
        trendingTracks: sampleOnlineTracks,
        recentReleases: sampleOnlineTracks,
        discoverMore: sampleOnlineTracks,
        recentlyPlayed: sampleListeningEvents,
        featuredTrack: sampleOnlineTracks.first,
      );

  static const LyricsData sampleSyncedLyrics = LyricsData(
    isSynced: true,
    source: 'test_fixture',
    lines: <LyricLine>[
      LyricLine(time: Duration(seconds: 0), text: 'First velvet note in the quiet room'),
      LyricLine(time: Duration(seconds: 15), text: 'Needle settles on the spinning sleeve'),
      LyricLine(time: Duration(seconds: 35), text: 'Warm champagne glows across the waveform'),
      LyricLine(time: Duration(seconds: 60), text: 'Every frequency in obsidian calm'),
      LyricLine(time: Duration(seconds: 90), text: 'Echoes linger past the final bar'),
      LyricLine(time: Duration(seconds: 130), text: 'Silence returns to the archival stage'),
    ],
  );

  static const AuthUser sampleAuthUser = AuthUser(
    uid: 'user_e2e_1',
    email: 'listener@miee.app',
    displayName: 'Revanth',
    isEmailVerified: true,
  );

  static UserProfile get sampleCompletedProfile => UserProfile(
        uid: 'user_e2e_1',
        displayName: 'Revanth',
        username: 'revanth',
        email: 'listener@miee.app',
        onboardingCompleted: true,
        selectedArtistIds: const <String>['art_1', '491', '1516162'],
        selectedArtists:
            sampleOnlineArtists.take(3).map((a) => a.toSummary()).toList(),
        preferredLanguages: const <String>['English', 'Tamil', 'Hindi'],
        createdAt: DateTime(2025, 1, 1),
        updatedAt: DateTime(2026, 11, 30),
      );

  static UserProfile get sampleIncompleteProfile => UserProfile(
        uid: 'user_e2e_1',
        displayName: 'Revanth',
        username: 'revanth',
        email: 'listener@miee.app',
        onboardingCompleted: false,
        createdAt: DateTime(2026, 11, 30),
        updatedAt: DateTime(2026, 11, 30),
      );
}
