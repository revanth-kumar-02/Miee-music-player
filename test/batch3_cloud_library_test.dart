import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/library/data/cloud_library_repository.dart';
import 'package:Miee/features/library/domain/cloud_library_models.dart';
import 'package:Miee/features/library/providers/cloud_library_providers.dart';

/// In-memory fake mimicking per-user RLS isolation and multi-device cloud state.
class _FakeCloudLibraryBackend implements CloudLibraryRepository {
  final Map<String, Map<String, SavedAlbum>> remoteAlbums = {};
  final Map<String, Map<String, FollowedArtist>> remoteArtists = {};
  final Map<String, List<SavedAlbum>> localAlbumCache = {};
  final Map<String, List<FollowedArtist>> localArtistCache = {};

  bool failFetch = false;
  bool failSave = false;
  bool failRemove = false;

  @override
  Future<List<SavedAlbum>> fetchSavedAlbums(String userId) async {
    if (failFetch) throw Exception('Network timeout');
    final list = (remoteAlbums[userId]?.values.toList() ?? const <SavedAlbum>[])
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await cacheAlbums(userId, list);
    return list;
  }

  @override
  Future<void> saveAlbum(String userId, SavedAlbum album) async {
    if (failSave) throw Exception('Supabase write failed');
    remoteAlbums.putIfAbsent(userId, () => {})[album.albumKey] = album;
  }

  @override
  Future<void> removeSavedAlbum(String userId, String albumKey) async {
    if (failRemove) throw Exception('Supabase delete failed');
    remoteAlbums[userId]?.remove(albumKey);
  }

  @override
  Future<List<FollowedArtist>> fetchFollowedArtists(String userId) async {
    if (failFetch) throw Exception('Network timeout');
    final list = (remoteArtists[userId]?.values.toList() ??
        const <FollowedArtist>[])
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await cacheArtists(userId, list);
    return list;
  }

  @override
  Future<void> followArtist(String userId, FollowedArtist artist) async {
    if (failSave) throw Exception('Supabase write failed');
    remoteArtists.putIfAbsent(userId, () => {})[artist.artistKey] = artist;
  }

  @override
  Future<void> unfollowArtist(String userId, String artistKey) async {
    if (failRemove) throw Exception('Supabase delete failed');
    remoteArtists[userId]?.remove(artistKey);
  }

  @override
  List<SavedAlbum> readCachedAlbums(String userId) =>
      List.unmodifiable(localAlbumCache[userId] ?? const []);

  @override
  Future<void> cacheAlbums(String userId, List<SavedAlbum> albums) async {
    localAlbumCache[userId] = List.of(albums);
  }

  @override
  List<FollowedArtist> readCachedArtists(String userId) =>
      List.unmodifiable(localArtistCache[userId] ?? const []);

  @override
  Future<void> cacheArtists(
    String userId,
    List<FollowedArtist> artists,
  ) async {
    localArtistCache[userId] = List.of(artists);
  }

  @override
  Future<void> clearCacheForUser(String userId) async {
    localAlbumCache.remove(userId);
    localArtistCache.remove(userId);
  }
}

SavedAlbum _album({
  required String title,
  List<String> artists = const ['Artist One'],
  String provider = 'itunes',
  int? year = 2026,
  DateTime? createdAt,
}) {
  return SavedAlbum(
    albumKey: SavedAlbum.computeKey(title: title, artists: artists),
    title: title,
    artists: artists,
    provider: provider,
    releaseYear: year,
    artworkUrl: 'https://example.com/art.jpg',
    createdAt: createdAt ?? DateTime.utc(2026, 12, 1),
  );
}

FollowedArtist _artist({
  required String name,
  String provider = 'itunes',
  DateTime? createdAt,
}) {
  return FollowedArtist(
    artistKey: FollowedArtist.computeKey(name),
    name: name,
    provider: provider,
    artworkUrl: 'https://example.com/artist.jpg',
    createdAt: createdAt ?? DateTime.utc(2026, 12, 1),
  );
}

void main() {
  group('Batch 3 — Saved Albums & Followed Artists', () {
    test(
        '1, 2 & 3. Save, unsave, and prevent duplicate saved albums across providers',
        () async {
      final backend = _FakeCloudLibraryBackend();
      final notifier = SavedAlbumsNotifier(backend, 'user-a');
      await Future<void>.delayed(Duration.zero);

      final albItunes = _album(
        title: 'Scene (Original Motion Picture Soundtrack)',
        artists: ['Sushin Shyam', 'Rajpriyan'],
        provider: 'itunes',
      );
      final albYoutube = _album(
        title: 'Scene',
        artists: ['Rajpriyan', 'Sushin Shyam'],
        provider: 'youtube',
      );
      expect(albItunes.albumKey, albYoutube.albumKey);

      final saved = await notifier.saveAlbum(albItunes);
      expect(saved, isTrue);
      expect(notifier.state.items.length, 1);

      // Duplicate save from another provider is ignored cleanly.
      await notifier.saveAlbum(albYoutube);
      expect(notifier.state.items.length, 1);

      final removed = await notifier.removeAlbum(albItunes.albumKey);
      expect(removed, isTrue);
      expect(notifier.state.items, isEmpty);
      expect(backend.remoteAlbums['user-a'], isEmpty);

      notifier.dispose();
    });

    test('4 & 11. Saved albums restore and sync across Device A and Device B',
        () async {
      final backend = _FakeCloudLibraryBackend();
      final deviceA = SavedAlbumsNotifier(backend, 'user-a');
      await Future<void>.delayed(Duration.zero);

      final album = _album(title: 'Vikram', artists: ['Anirudh Ravichander']);
      await deviceA.saveAlbum(album);

      // Device B signs into the same account and sees the saved album.
      final deviceB = SavedAlbumsNotifier(backend, 'user-a');
      await deviceB.refresh();
      expect(deviceB.state.containsKey(album.albumKey), isTrue);

      // Device B removes it; Device A sees the removal after refresh.
      await deviceB.removeAlbum(album.albumKey);
      await deviceA.refresh();
      expect(deviceA.state.containsKey(album.albumKey), isFalse);

      deviceA.dispose();
      deviceB.dispose();
    });

    test(
        '5, 6, 7 & 8. Follow, unfollow, deduplicate, and restore followed artists',
        () async {
      final backend = _FakeCloudLibraryBackend();
      final deviceA = FollowedArtistsNotifier(backend, 'user-a');
      await Future<void>.delayed(Duration.zero);

      final a1 = _artist(name: 'A. R. Rahman', provider: 'itunes');
      final a2 = _artist(name: 'A.R. Rahman', provider: 'youtube');
      expect(a1.artistKey, a2.artistKey);

      await deviceA.followArtist(a1);
      await deviceA.followArtist(a2);
      expect(deviceA.state.items.length, 1);

      final deviceB = FollowedArtistsNotifier(backend, 'user-a');
      await deviceB.refresh();
      expect(deviceB.state.containsKey(a1.artistKey), isTrue);

      await deviceB.unfollowArtist(a1.artistKey);
      await deviceA.refresh();
      expect(deviceA.state.items, isEmpty);

      deviceA.dispose();
      deviceB.dispose();
    });

    test(
        '12, 13 & 14. Offline cache persists on fetch error and rolls back failed save/remove',
        () async {
      final backend = _FakeCloudLibraryBackend();
      final album = _album(title: 'Cached Album');
      await backend.cacheAlbums('user-a', [album]);
      backend.failFetch = true;

      final notifier = SavedAlbumsNotifier(backend, 'user-a');
      await notifier.refresh();
      // Valid cached data retained despite network timeout.
      expect(notifier.state.items, [album]);
      expect(notifier.state.errorMessage, isNotNull);

      // Failed removal rolls back optimistic deletion.
      backend.failRemove = true;
      final removeOk = await notifier.removeAlbum(album.albumKey);
      expect(removeOk, isFalse);
      expect(notifier.state.containsKey(album.albumKey), isTrue);

      // Failed save rolls back optimistic insertion.
      final newAlbum = _album(title: 'Unsaved Album');
      backend.failSave = true;
      final saveOk = await notifier.saveAlbum(newAlbum);
      expect(saveOk, isFalse);
      expect(notifier.state.containsKey(newAlbum.albumKey), isFalse);

      notifier.dispose();
    });

    test(
        '10, 15, 16 & 17. User isolation, account switching, sign-out cleanup, and empty states',
        () async {
      final backend = _FakeCloudLibraryBackend();
      final albA = _album(title: 'User A Album');
      final notifierA = SavedAlbumsNotifier(backend, 'user-a');
      await Future<void>.delayed(Duration.zero);
      await notifierA.saveAlbum(albA);

      // User B sees strictly empty library (no leakage from User A).
      final notifierB = SavedAlbumsNotifier(backend, 'user-b');
      await notifierB.refresh();
      expect(notifierB.state.items, isEmpty);

      // Signed-out user (null userId) gets empty state and cannot save.
      final signedOut = SavedAlbumsNotifier(backend, null);
      expect(signedOut.state.items, isEmpty);
      expect(await signedOut.saveAlbum(albA), isFalse);

      notifierA.dispose();
      notifierB.dispose();
      signedOut.dispose();
    });

    test('JSON round-trip preserves multi-artist album & artist fields', () {
      final album = _album(
        title: 'Dual Artist Album',
        artists: ['Artist A', 'Artist B'],
        year: 2025,
      );
      final parsedAlbum = SavedAlbum.fromJson(album.toJson());
      expect(parsedAlbum.albumKey, album.albumKey);
      expect(parsedAlbum.artists, ['Artist A', 'Artist B']);
      expect(parsedAlbum.releaseYear, 2025);

      final artist = _artist(name: 'Sushin Shyam');
      final parsedArtist = FollowedArtist.fromJson(artist.toJson());
      expect(parsedArtist.artistKey, artist.artistKey);
      expect(parsedArtist.name, 'Sushin Shyam');
    });
  });
}
