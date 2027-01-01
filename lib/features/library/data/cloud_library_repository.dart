import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/storage/hive_boxes.dart';
import '../../../core/sync/supabase_config.dart';
import '../domain/cloud_library_models.dart';

/// Repository for cloud-persisted Saved Albums and Followed Artists.
///
/// Supabase (`public.saved_albums` and `public.followed_artists`) is the
/// authoritative source of truth. Hive stores a per-user cache strictly keyed
/// by `userId` so one account's library can never leak into another account.
abstract class CloudLibraryRepository {
  Future<List<SavedAlbum>> fetchSavedAlbums(String userId);
  Future<void> saveAlbum(String userId, SavedAlbum album);
  Future<void> removeSavedAlbum(String userId, String albumKey);

  Future<List<FollowedArtist>> fetchFollowedArtists(String userId);
  Future<void> followArtist(String userId, FollowedArtist artist);
  Future<void> unfollowArtist(String userId, String artistKey);

  List<SavedAlbum> readCachedAlbums(String userId);
  Future<void> cacheAlbums(String userId, List<SavedAlbum> albums);

  List<FollowedArtist> readCachedArtists(String userId);
  Future<void> cacheArtists(String userId, List<FollowedArtist> artists);

  Future<void> clearCacheForUser(String userId);
}

class SupabaseCloudLibraryRepository implements CloudLibraryRepository {
  static String _albumsCacheKey(String userId) => 'cloud_saved_albums_$userId';
  static String _artistsCacheKey(String userId) =>
      'cloud_followed_artists_$userId';

  SupabaseClient get _client {
    if (!SupabaseConfig.hasActiveSupabase) {
      throw Exception('Cloud library is unavailable in offline mode.');
    }
    return Supabase.instance.client;
  }

  Box<dynamic>? get _prefsBox => Hive.isBoxOpen(HiveBoxes.preferences)
      ? Hive.box(HiveBoxes.preferences)
      : null;

  @override
  Future<List<SavedAlbum>> fetchSavedAlbums(String userId) async {
    final rows = await _client
        .from('saved_albums')
        .select()
        .eq('user_id', userId)
        .order('created_at', ascending: false);

    final albums = (rows as List)
        .whereType<Map<String, dynamic>>()
        .map(SavedAlbum.fromJson)
        .toList();
    await cacheAlbums(userId, albums);
    return albums;
  }

  @override
  Future<void> saveAlbum(String userId, SavedAlbum album) async {
    await _client.from('saved_albums').upsert(
          album.toSupabaseRow(userId),
          onConflict: 'user_id,album_key',
        );
  }

  @override
  Future<void> removeSavedAlbum(String userId, String albumKey) async {
    await _client
        .from('saved_albums')
        .delete()
        .eq('user_id', userId)
        .eq('album_key', albumKey);
  }

  @override
  Future<List<FollowedArtist>> fetchFollowedArtists(String userId) async {
    final rows = await _client
        .from('followed_artists')
        .select()
        .eq('user_id', userId)
        .order('created_at', ascending: false);

    final artists = (rows as List)
        .whereType<Map<String, dynamic>>()
        .map(FollowedArtist.fromJson)
        .toList();
    await cacheArtists(userId, artists);
    return artists;
  }

  @override
  Future<void> followArtist(String userId, FollowedArtist artist) async {
    await _client.from('followed_artists').upsert(
          artist.toSupabaseRow(userId),
          onConflict: 'user_id,artist_key',
        );
  }

  @override
  Future<void> unfollowArtist(String userId, String artistKey) async {
    await _client
        .from('followed_artists')
        .delete()
        .eq('user_id', userId)
        .eq('artist_key', artistKey);
  }

  @override
  List<SavedAlbum> readCachedAlbums(String userId) {
    final box = _prefsBox;
    if (box == null) return const [];
    try {
      final raw = box.get(_albumsCacheKey(userId)) as String?;
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(SavedAlbum.fromJson)
          .toList();
    } catch (e) {
      debugPrint('[CloudLibraryRepository] Failed to read albums cache: $e');
      return const [];
    }
  }

  @override
  Future<void> cacheAlbums(String userId, List<SavedAlbum> albums) async {
    final box = _prefsBox;
    if (box == null) return;
    await box.put(
      _albumsCacheKey(userId),
      jsonEncode(albums.map((a) => a.toJson()).toList()),
    );
  }

  @override
  List<FollowedArtist> readCachedArtists(String userId) {
    final box = _prefsBox;
    if (box == null) return const [];
    try {
      final raw = box.get(_artistsCacheKey(userId)) as String?;
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(FollowedArtist.fromJson)
          .toList();
    } catch (e) {
      debugPrint('[CloudLibraryRepository] Failed to read artists cache: $e');
      return const [];
    }
  }

  @override
  Future<void> cacheArtists(
    String userId,
    List<FollowedArtist> artists,
  ) async {
    final box = _prefsBox;
    if (box == null) return;
    await box.put(
      _artistsCacheKey(userId),
      jsonEncode(artists.map((a) => a.toJson()).toList()),
    );
  }

  @override
  Future<void> clearCacheForUser(String userId) async {
    final box = _prefsBox;
    if (box == null) return;
    await box.delete(_albumsCacheKey(userId));
    await box.delete(_artistsCacheKey(userId));
  }
}
