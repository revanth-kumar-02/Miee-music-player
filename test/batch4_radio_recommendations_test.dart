import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/library/domain/cloud_library_models.dart';
import 'package:Miee/features/recommendations/data/radio_service.dart';
import 'package:Miee/features/recommendations/domain/radio_models.dart';
import 'package:Miee/features/youtube/domain/song_language_classifier.dart';
import 'package:Miee/shared/models/track.dart';

Track _track({
  required String id,
  required String title,
  required String artist,
  String? album,
  String? sourceId,
  String? expectedLanguage,
  String duration = '3:30',
}) {
  return Track(
    id: id,
    title: title,
    artist: artist,
    albumName: album,
    sourceId: sourceId,
    expectedLanguage: expectedLanguage,
    languageCertainty:
        expectedLanguage != null ? LanguageCertainty.known : null,
    duration: duration,
    imageUrl: '',
    filePath: 'https://www.youtube.com/watch?v=$id',
    sourceProvider: 'youtube',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Batch 4 — Song & Artist Radio + Recommendation Intelligence', () {
    test(
        '1 & 3. Song Radio generates ranked tracks influenced by seed track & excludes seed itself',
        () async {
      final service = RadioService();
      final seed = _track(
        id: 'seed1234567',
        title: 'Main Theme',
        artist: 'Composer Alpha',
        expectedLanguage: 'Tamil',
      );
      final pool = [
        seed,
        _track(
          id: 'cand1111111',
          title: 'Melody One',
          artist: 'Composer Alpha',
          expectedLanguage: 'Tamil',
        ),
        _track(
          id: 'cand2222222',
          title: 'Beat Two',
          artist: 'Artist Beta',
          expectedLanguage: 'Tamil',
        ),
        _track(
          id: 'cand3333333',
          title: 'Song Three',
          artist: 'Artist Gamma',
          expectedLanguage: 'Hindi',
        ),
      ];

      final res = await service.generateSongRadio(
        seedTrack: seed,
        candidatePoolOverride: pool,
        limit: 10,
      );

      expect(res.isEmptyPool, isFalse);
      expect(res.tracks.any((t) => t.id == seed.id), isFalse);
      expect(res.tracks.length, 3);
      expect(res.tracks.first.artist, 'Composer Alpha');
    });

    test(
        '2 & 4. Artist Radio includes seed + similar artists and documents missing similar-artist metadata',
        () async {
      final service = RadioService();
      final pool = [
        _track(id: 'art11111111', title: 'Hit A', artist: 'Seed Artist'),
        _track(id: 'art22222222', title: 'Hit B', artist: 'Similar Artist'),
        _track(id: 'art33333333', title: 'Hit C', artist: 'Other Artist'),
      ];

      final res = await service.generateArtistRadio(
        artistName: 'Seed Artist',
        similarArtistsOverride: const ['Similar Artist'],
        candidatePoolOverride: pool,
        limit: 10,
      );

      expect(res.similarArtistsUsed, ['Similar Artist']);
      expect(res.tracks.length, 3);
      expect(res.tracks[0].artist, 'Seed Artist');
      expect(res.tracks[1].artist, 'Similar Artist');

      // When no similar artists exist, diagnostics explicitly document it without fabricating artists.
      service.clearRecentMemory();
      final fallbackRes = await service.generateArtistRadio(
        artistName: 'Seed Artist',
        similarArtistsOverride: const [],
        candidatePoolOverride: pool,
        limit: 10,
      );
      expect(fallbackRes.similarArtistsUsed, isEmpty);
      expect(
        fallbackRes.diagnostics
            .any((d) => d.contains('No reliable similar-artist metadata')),
        isTrue,
      );
    });

    test(
        '5 & 6. Adaptive language affinity prioritizes verified match over unknown while keeping other languages eligible',
        () async {
      final service = RadioService();
      final seed = _track(
        id: 'lang_seed00',
        title: 'Seed Song',
        artist: 'Artist A',
        expectedLanguage: 'Tamil',
      );
      final pool = [
        _track(
          id: 'lang_unk000',
          title: 'Unknown Track',
          artist: 'Artist B',
        ),
        _track(
          id: 'lang_eng000',
          title: 'English Track',
          artist: 'Artist C',
          expectedLanguage: 'English',
        ),
        _track(
          id: 'lang_tam000',
          title: 'Tamil Track',
          artist: 'Artist D',
          expectedLanguage: 'Tamil',
        ),
      ];

      final res = await service.generateSongRadio(
        seedTrack: seed,
        signals:
            const RadioContextSignals(preferredLanguages: ['Tamil', 'English']),
        candidatePoolOverride: pool,
        limit: 10,
      );

      expect(res.tracks.length, 3); // Different language is NOT hard-rejected.
      expect(res.tracks[0].id,
          'lang_tam000'); // Verified seed language ranks first.
      expect(
          res.tracks[1].id, 'lang_eng000'); // Preferred language beats unknown.
      expect(res.tracks[2].id,
          'lang_unk000'); // Unknown does not dominate verified matches.
    });

    test(
        '7 & 8. Cross-provider duplicates and recent radio recommendations are excluded',
        () async {
      final service = RadioService();
      final seed = _track(id: 'dup_seed000', title: 'Seed', artist: 'A');
      final pool = [
        _track(
          id: 'itunes_12345',
          title: 'Same Song',
          artist: 'Artist X',
          sourceId: 'yt_same_001',
        ),
        _track(
          id: 'yt_same_001',
          title: 'Same Song',
          artist: 'Artist X',
        ),
        _track(
          id: 'unique_9999',
          title: 'Fresh Song',
          artist: 'Artist Y',
        ),
      ];

      final round1 = await service.generateSongRadio(
        seedTrack: seed,
        candidatePoolOverride: pool,
        limit: 10,
      );
      expect(round1.tracks.length, 2);

      // Second consecutive generation remembers round 1 recommendations and does not repeat them.
      final round2 = await service.generateSongRadio(
        seedTrack: seed,
        candidatePoolOverride: pool,
        limit: 10,
      );
      expect(round2.tracks, isEmpty);
      expect(round2.isEmptyPool, isTrue);
    });

    test(
        '9. Artist diversity caps prevent a single artist from dominating the queue',
        () async {
      final service = RadioService();
      final seed =
          _track(id: 'div_seed000', title: 'Seed', artist: 'Seed Artist');
      final pool = [
        for (int i = 0; i < 6; i++)
          _track(id: 'same_$i', title: 'Song $i', artist: 'Mono Artist'),
        _track(id: 'other_1', title: 'Other Song', artist: 'Diverse Artist'),
      ];

      final res = await service.generateSongRadio(
        seedTrack: seed,
        candidatePoolOverride: pool,
        limit: 10,
      );

      final monoCount =
          res.tracks.where((t) => t.artist == 'Mono Artist').length;
      expect(monoCount, lessThanOrEqualTo(2));
      expect(res.tracks.any((t) => t.artist == 'Diverse Artist'), isTrue);
    });

    test(
        '11, 12, 13 & 14. Likes, saved albums, followed artists boost; >=2 skips penalize; failed IDs excluded',
        () async {
      final service = RadioService();
      final seed = _track(id: 'sig_seed000', title: 'Seed', artist: 'Seed');
      final likedTrack = _track(
        id: 'liked_11111',
        title: 'Liked Song',
        artist: 'Artist L',
        album: 'Saved Alb',
      );
      final skippedTrack = _track(
        id: 'skip_222222',
        title: 'Skipped Song',
        artist: 'Artist S',
      );
      final failedTrack = _track(
        id: 'fail_333333',
        title: 'Failed Song',
        artist: 'Artist F',
      );

      final res = await service.generateSongRadio(
        seedTrack: seed,
        candidatePoolOverride: [failedTrack, skippedTrack, likedTrack],
        signals: RadioContextSignals(
          likedTrackKeys: {'liked_11111'},
          savedAlbumKeys: {
            SavedAlbum.computeKey(title: 'Saved Alb', artists: ['Artist L']),
          },
          followedArtistKeys: {FollowedArtist.computeKey('Artist L')},
          skipCountsByTrackKey: {'skippedsong|artists': 3},
          failedVideoIds: {'fail_333333'},
        ),
        limit: 10,
      );

      expect(res.tracks.any((t) => t.id == 'fail_333333'), isFalse);
      expect(res.tracks.first.id, 'liked_11111');
      expect(res.tracks.last.id, 'skip_222222');
    });

    test('15. Empty candidate pool returns clean empty state without throwing',
        () async {
      final service = RadioService();
      final res = await service.generateSongRadio(
        seedTrack: _track(id: 'empty_seed', title: 'Empty', artist: 'Artist'),
        candidatePoolOverride: const [],
      );
      expect(res.tracks, isEmpty);
      expect(res.isEmptyPool, isTrue);
    });

    test(
        'Batch 4.1 — Rejects reaction videos, compilations, mashups, slowed/fan edits, and alternate uploads of seed or duplicate songs',
        () async {
      final service = RadioService();
      final seed = _track(
        id: 'seed_beer00',
        title: 'Beer Song',
        artist: 'Diesel',
        expectedLanguage: 'Tamil',
      );
      final pool = [
        // Alternate uploads of the seed song itself
        _track(
            id: 'b1',
            title: 'Beer Song',
            artist: 'Echo Pulse',
            duration: '3:27'),
        _track(
            id: 'b2',
            title: 'Beer Song - Diesel',
            artist: 'Mu6ic2.5',
            duration: '5:42'),
        // Mashups / fan edits
        _track(
            id: 'm1',
            title: 'ALAAKAA LOOVA X SPIDERMAN',
            artist: 'EFX EDITX',
            duration: '3:31'),
        _track(
            id: 'm2',
            title: 'ALAAKAA LOOVA × VIRAT',
            artist: 'Dripfxz cutz',
            duration: '1:46'),
        _track(
            id: 'm3',
            title: 'Alaakaa Loova X Pistah',
            artist: 'ParichayPictures',
            duration: '3:19'),
        // Slowed version
        _track(
            id: 's1',
            title: 'Alaakaa Loova (Slowed - Reverb)',
            artist: 'Cricxter',
            duration: '3:22'),
        // Multiple lyrical/reupload duplicates of the same song
        _track(
            id: 'a1',
            title: 'Alaakaa Loova Lyrical (Tamil)',
            artist: 'Echo Haven',
            duration: '3:31'),
        _track(
            id: 'a2',
            title: 'Alaakaa Loova Lyrical (Tamil)',
            artist: 'Beat Wave',
            duration: '3:30'),
        _track(
            id: 'a3',
            title: 'Alaakaa Loova lyrics(TAMIL)',
            artist: 'KING1898',
            duration: '3:37'),
        // 46-minute compilation video
        _track(
            id: 'c1',
            title: 'Best of 2026 - Video Playlist',
            artist: 'Saregama Tamil',
            duration: '46:14'),
        // Reaction video
        _track(
            id: 'r1',
            title: 'Australian Couple React to Song',
            artist: 'Shania and Eddie',
            duration: '5:45'),
        // Genuine distinct track
        _track(
            id: 'g1',
            title: 'FA FA FA',
            artist: 'Dhanush',
            duration: '2:55',
            expectedLanguage: 'Tamil'),
      ];

      final res = await service.generateSongRadio(
        seedTrack: seed,
        candidatePoolOverride: pool,
        limit: 15,
      );

      final titles = res.tracks.map((t) => t.title).toList();
      // Only ONE Alaakaa Loova upload + the genuine FA FA FA track should remain.
      expect(titles.contains('FA FA FA'), isTrue);
      expect(titles.where((t) => t.toLowerCase().contains('beer song')).isEmpty,
          isTrue);
      expect(titles.where((t) => t.toLowerCase().contains('react')).isEmpty,
          isTrue);
      expect(
          titles.where((t) => t.toLowerCase().contains('best of 2026')).isEmpty,
          isTrue);
      expect(titles.where((t) => t.toLowerCase().contains('slowed')).isEmpty,
          isTrue);
      expect(
          titles.where((t) => t.toLowerCase().contains(' x ')).isEmpty, isTrue);
      expect(
          titles.where((t) => t.toLowerCase().contains('alaakaa loova')).length,
          1);
      expect(
          res.diagnostics.any((d) => d.contains('versionRejected=')), isTrue);
      expect(
          res.diagnostics.any((d) => d.contains('durationRejected=')), isTrue);
    });
  });
}
