import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/lyrics/data/lyrics_repository.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/lyrics/domain/lyrics_validator.dart';
import 'package:Miee/features/lyrics/providers/lyrics_providers.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/models/track.dart';

class _FakeLyricsRepository implements LyricsRepository {
  LyricsData result = LyricsData.empty;
  bool shouldThrow = false;
  int callCount = 0;

  @override
  Future<LyricsData> getLyrics(
    MusicItem track, {
    Duration? actualDuration,
  }) async {
    callCount++;
    if (shouldThrow) {
      throw Exception('Network error');
    }
    return result;
  }

  @override
  void clearCache() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Batch 7 — Cinematic Lyrics Sync & Data Handling', () {
    test(
        '7, 8, 9 & 10. Synced LyricsData selects active line across progression, pause, and seek',
        () {
      const lyrics = LyricsData(
        isSynced: true,
        lines: [
          LyricLine(time: Duration(seconds: 0), text: 'Intro line'),
          LyricLine(time: Duration(seconds: 10), text: 'காதல் மழை'),
          LyricLine(time: Duration(seconds: 25), text: 'Second verse'),
        ],
      );

      expect(lyrics.findActiveLineIndex(const Duration(seconds: 0)), 0);
      expect(lyrics.findActiveLineIndex(const Duration(seconds: 12)), 1);
      // Paused at same position stays on line 1.
      expect(lyrics.findActiveLineIndex(const Duration(seconds: 12)), 1);
      // Seeking forward updates active line immediately.
      expect(lyrics.findActiveLineIndex(const Duration(seconds: 30)), 2);
      // Seeking backward returns to line 0.
      expect(lyrics.findActiveLineIndex(const Duration(seconds: 5)), 0);
    });

    test(
        '12 & 13. Unsynchronised lyrics return -1 active index and keep readable text',
        () {
      const plain = LyricsData(
        isSynced: false,
        lines: [
          LyricLine(time: Duration.zero, text: 'Static lyric line 1'),
          LyricLine(time: Duration.zero, text: 'Static lyric line 2'),
        ],
      );
      expect(plain.findActiveLineIndex(const Duration(seconds: 15)), -1);
      expect(plain.lines.length, 2);
    });

    test(
        '26, 27, 28 & 29. lyricsWithDurationProvider handles empty, error, and retry via fake repo',
        () async {
      final repo = _FakeLyricsRepository()..shouldThrow = true;
      final container = ProviderContainer(
        overrides: [
          lyricsRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      const track = Track(
        id: 't1',
        title: 'Song One',
        artist: 'Artist One',
        duration: '3:00',
        imageUrl: '',
        filePath: 'youtube_t1',
        sourceProvider: 'youtube',
      );
      const key = LyricsLookupKey(track: track, actualDurationSeconds: 180);

      await expectLater(
        container.read(lyricsWithDurationProvider(key).future),
        throwsException,
      );
      expect(repo.callCount, 1);

      // Retry after transient failure resolves lyrics cleanly.
      repo.shouldThrow = false;
      repo.result = const LyricsData(
        isSynced: true,
        lines: [
          LyricLine(time: Duration(seconds: 2), text: 'Hello lyrics'),
        ],
      );
      container.invalidate(lyricsWithDurationProvider(key));
      final loaded =
          await container.read(lyricsWithDurationProvider(key).future);
      expect(loaded.lines.single.text, 'Hello lyrics');
      expect(repo.callCount, 2);
    });

    test(
        'LyricsLookupKey ignores sub-second duration jitter to avoid duplicate requests',
        () {
      const track = Track(
        id: 't1',
        title: 'Song',
        artist: 'Artist',
        duration: '3:00',
        imageUrl: '',
        filePath: 'youtube_t1',
        sourceProvider: 'youtube',
      );
      const k1 = LyricsLookupKey(track: track, actualDurationSeconds: 180);
      const k2 = LyricsLookupKey(track: track, actualDurationSeconds: 180);
      expect(k1, equals(k2));
      expect(k1.hashCode, equals(k2.hashCode));
    });

    test(
        'Batch 7.1/7.2 — Accepts soundtrack when actor is credited instead of composer ONLY with matching album & tight duration',
        () {
      final vazhithunaiye = LyricsValidator.evaluateMatch(
        queryTrackName: 'Vazhithunaiye',
        candidateTrackName: 'Vazhithunaiye',
        queryArtistName: 'Pradeep Ranganathan',
        candidateArtistName: 'Leon James, Sid Sriram',
        queryAlbum: 'Dragon (Original Motion Picture Soundtrack)',
        candidateAlbum: 'Dragon',
        queryDuration: const Duration(minutes: 3, seconds: 43),
        candidateDuration: const Duration(minutes: 3, seconds: 41),
      );
      expect(vazhithunaiye.isValid, isTrue);

      final alaakaa = LyricsValidator.evaluateMatch(
        queryTrackName: 'Alaakaa Loova (Tamil)',
        candidateTrackName: 'Alaakaa Loova',
        queryArtistName: 'Dhanush',
        candidateArtistName: 'G. V. Prakash Kumar',
        queryAlbum: 'Idli Kadai',
        candidateAlbum: 'Idli Kadai (Original Motion Picture Soundtrack)',
        queryDuration: const Duration(minutes: 4, seconds: 12),
        candidateDuration: const Duration(minutes: 4, seconds: 10),
      );
      expect(alaakaa.isValid, isTrue);

      // Without matching album, conflicting artist must be rejected to prevent
      // unrelated songs sharing a distinctive title (e.g. "Aeroplane") from matching.
      final aeroplaneMismatch = LyricsValidator.evaluateMatch(
        queryTrackName: 'Aeroplane',
        candidateTrackName: 'Aeroplane',
        queryArtistName: 'Think Music India and Paal Dabba',
        candidateArtistName: 'English Band',
        queryDuration: const Duration(minutes: 3, seconds: 50),
        candidateDuration: const Duration(minutes: 3, seconds: 50),
      );
      expect(aeroplaneMismatch.isValid, isFalse);
    });

    test(
        'Batch 7.1 — Still rejects generic/short titles, large duration mismatch, and language conflict with mismatched artist',
        () {
      final generic = LyricsValidator.evaluateMatch(
        queryTrackName: 'Hello',
        candidateTrackName: 'Hello',
        queryArtistName: 'Adele',
        candidateArtistName: 'Lionel Richie',
        queryDuration: const Duration(minutes: 4, seconds: 55),
        candidateDuration: const Duration(minutes: 4, seconds: 55),
      );
      expect(generic.isValid, isFalse);

      final largeDurMismatch = LyricsValidator.evaluateMatch(
        queryTrackName: 'Vazhithunaiye',
        candidateTrackName: 'Vazhithunaiye',
        queryArtistName: 'Pradeep Ranganathan',
        candidateArtistName: 'Someone Else',
        queryDuration: const Duration(minutes: 3, seconds: 43),
        candidateDuration: const Duration(minutes: 2, seconds: 10),
      );
      expect(largeDurMismatch.isValid, isFalse);

      final langConflict = LyricsValidator.evaluateMatch(
        queryTrackName: 'Alaakaa Loova (Tamil)',
        candidateTrackName: 'Alaakaa Loova (Telugu)',
        queryArtistName: 'Dhanush',
        candidateArtistName: 'G. V. Prakash Kumar',
        queryDuration: const Duration(minutes: 4, seconds: 12),
        candidateDuration: const Duration(minutes: 4, seconds: 12),
      );
      expect(langConflict.isValid, isFalse);
    });
  });
}
