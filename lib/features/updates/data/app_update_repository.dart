import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/storage/hive_boxes.dart';
import '../domain/app_release.dart';

typedef ActiveReleaseFetcher = Future<AppRelease?> Function();
typedef SignedApkUrlResolver = Future<String> Function(String storagePath);
typedef UpdatesDirectoryResolver = Future<Directory> Function();

enum AppUpdateErrorKind {
  notFound,
  permissionDenied,
  expiredUrl,
  network,
  invalidMetadata,
  sizeMismatch,
  checksumMismatch,
}

/// Typed, user-safe exception for APK download & verification failures.
/// Never contains signed URL tokens or credentials.
class AppUpdateDownloadException implements Exception {
  final AppUpdateErrorKind kind;
  final String userMessage;
  final String? releaseId;
  final int? versionCode;
  final String? bucket;
  final String? objectPath;

  const AppUpdateDownloadException({
    required this.kind,
    required this.userMessage,
    this.releaseId,
    this.versionCode,
    this.bucket,
    this.objectPath,
  });

  @override
  String toString() => userMessage;
}

/// Repository handling release metadata retrieval, local caching, dismissal
/// persistence, APK downloading, and SHA-256 integrity verification.
class AppUpdateRepository {
  static const String releasesTable = 'app_releases';
  static const String releasesBucket = 'app-releases';
  static const Duration metadataCacheTtl = Duration(hours: 6);
  static const Duration signedUrlTtl = Duration(minutes: 10);

  final Dio _dio;
  final ActiveReleaseFetcher? _activeReleaseFetcherOverride;
  final SignedApkUrlResolver? _signedApkUrlResolverOverride;
  final UpdatesDirectoryResolver? _updatesDirOverride;
  final DateTime Function() _now;

  AppUpdateRepository({
    Dio? dio,
    ActiveReleaseFetcher? activeReleaseFetcher,
    SignedApkUrlResolver? signedApkUrlResolver,
    UpdatesDirectoryResolver? updatesDirResolver,
    DateTime Function()? now,
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
            )),
        _activeReleaseFetcherOverride = activeReleaseFetcher,
        _signedApkUrlResolverOverride = signedApkUrlResolver,
        _updatesDirOverride = updatesDirResolver,
        _now = now ?? DateTime.now;

  Box<dynamic>? get _prefsBox {
    try {
      if (Hive.isBoxOpen(HiveBoxes.preferences)) {
        return Hive.box<dynamic>(HiveBoxes.preferences);
      }
    } catch (_) {}
    return null;
  }

  /// Fetches the currently active release from Supabase.
  /// Returns `null` if no active release exists, metadata is malformed, or
  /// the request fails offline.
  Future<AppRelease?> fetchActiveRelease({bool useCache = true}) async {
    final override = _activeReleaseFetcherOverride;
    if (override != null) {
      return override();
    }

    if (useCache) {
      final cached = readCachedRelease(maxAge: metadataCacheTtl);
      if (cached != null) return cached;
    }

    try {
      final client = Supabase.instance.client;
      final row = await client
          .from(releasesTable)
          .select(
            'id, version_name, version_code, apk_storage_path, release_notes, '
            'is_active, is_mandatory, minimum_supported_version, apk_sha256, '
            'file_size, created_at, published_at',
          )
          .eq('is_active', true)
          .order('version_code', ascending: false)
          .limit(1)
          .maybeSingle();

      if (row == null) {
        await clearCachedRelease();
        return null;
      }

      final release = AppRelease.tryFromJson(Map<String, dynamic>.from(row));
      if (release == null) {
        debugPrint('[AppUpdate] Rejected malformed active release metadata.');
        return null;
      }

      await cacheRelease(release);
      return release;
    } catch (e) {
      debugPrint('[AppUpdate] Failed to fetch active release (offline/error): $e');
      return readCachedRelease();
    }
  }

  AppRelease? readCachedRelease({Duration? maxAge}) {
    final box = _prefsBox;
    if (box == null) return null;
    try {
      final rawJson = box.get(PreferenceKeys.cachedActiveReleaseJson) as String?;
      if (rawJson == null || rawJson.isEmpty) return null;
      if (maxAge != null) {
        final tsRaw = box.get(PreferenceKeys.lastUpdateCheckTimestamp) as int?;
        if (tsRaw == null) return null;
        final age = _now().difference(DateTime.fromMillisecondsSinceEpoch(tsRaw));
        if (age > maxAge) return null;
      }
      final map = jsonDecode(rawJson);
      if (map is! Map) return null;
      return AppRelease.tryFromJson(Map<String, dynamic>.from(map));
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheRelease(AppRelease release) async {
    final box = _prefsBox;
    if (box == null) return;
    await box.put(
      PreferenceKeys.cachedActiveReleaseJson,
      jsonEncode(release.toJson()),
    );
    await box.put(
      PreferenceKeys.lastUpdateCheckTimestamp,
      _now().millisecondsSinceEpoch,
    );
  }

  Future<void> clearCachedRelease() async {
    final box = _prefsBox;
    if (box == null) return;
    await box.delete(PreferenceKeys.cachedActiveReleaseJson);
    await box.put(
      PreferenceKeys.lastUpdateCheckTimestamp,
      _now().millisecondsSinceEpoch,
    );
  }

  int? getDismissedVersionCode() {
    final box = _prefsBox;
    if (box == null) return null;
    final raw = box.get(PreferenceKeys.dismissedUpdateVersionCode);
    return raw is int ? raw : null;
  }

  Future<void> saveDismissedVersionCode(int versionCode) async {
    final box = _prefsBox;
    if (box == null) return;
    await box.put(PreferenceKeys.dismissedUpdateVersionCode, versionCode);
  }

  Future<void> clearDismissedVersionCode() async {
    final box = _prefsBox;
    if (box == null) return;
    await box.delete(PreferenceKeys.dismissedUpdateVersionCode);
  }

  Future<Directory> _resolveUpdatesDir() async {
    final override = _updatesDirOverride;
    if (override != null) {
      final dir = await override();
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
    final appSupport = await getApplicationSupportDirectory();
    final dir = Directory(p.join(appSupport.path, 'updates'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Normalizes a Storage object path safely without altering valid
  /// `releases/...apk` paths (strips accidental leading slashes or a
  /// duplicated `app-releases/` bucket prefix).
  static String normalizeObjectPath(String rawPath) {
    var cleaned = rawPath.trim();
    while (cleaned.startsWith('/')) {
      cleaned = cleaned.substring(1);
    }
    const bucketPrefix = '$releasesBucket/';
    if (cleaned.startsWith(bucketPrefix)) {
      cleaned = cleaned.substring(bucketPrefix.length);
    }
    return cleaned;
  }

  /// Resolves a short-lived signed download URL from Supabase Storage.
  Future<String> resolveSignedDownloadUrl(
    String storagePath, {
    String? releaseId,
    int? versionCode,
  }) async {
    final normalizedPath = normalizeObjectPath(storagePath);
    if (!AppRelease.isValidStoragePath(normalizedPath)) {
      throw AppUpdateDownloadException(
        kind: AppUpdateErrorKind.invalidMetadata,
        userMessage: 'The update metadata is invalid. Please try again later.',
        releaseId: releaseId,
        versionCode: versionCode,
        bucket: releasesBucket,
        objectPath: normalizedPath,
      );
    }
    final override = _signedApkUrlResolverOverride;
    if (override != null) {
      return override(normalizedPath);
    }
    try {
      return await Supabase.instance.client.storage
          .from(releasesBucket)
          .createSignedUrl(normalizedPath, signedUrlTtl.inSeconds);
    } on StorageException catch (e) {
      final status = e.statusCode?.toString() ?? '';
      final msg = e.message.toLowerCase();
      debugPrint(
        '[AppUpdate] Storage error (release=$releaseId, build=$versionCode, '
        'bucket=$releasesBucket, path=$normalizedPath, status=$status, error=${e.error})',
      );
      if (status == '404' || msg.contains('not found') || e.error == 'not_found') {
        throw AppUpdateDownloadException(
          kind: AppUpdateErrorKind.notFound,
          userMessage:
              'The update file could not be found. Please try again later.',
          releaseId: releaseId,
          versionCode: versionCode,
          bucket: releasesBucket,
          objectPath: normalizedPath,
        );
      }
      if (status == '403' || msg.contains('denied') || msg.contains('unauthorized')) {
        throw AppUpdateDownloadException(
          kind: AppUpdateErrorKind.permissionDenied,
          userMessage:
              'You do not have permission to download this update right now.',
          releaseId: releaseId,
          versionCode: versionCode,
          bucket: releasesBucket,
          objectPath: normalizedPath,
        );
      }
      throw AppUpdateDownloadException(
        kind: AppUpdateErrorKind.network,
        userMessage: 'Unable to reach update storage. Please try again.',
        releaseId: releaseId,
        versionCode: versionCode,
        bucket: releasesBucket,
        objectPath: normalizedPath,
      );
    }
  }

  /// Downloads [release]'s APK to an app-private directory, streams progress,
  /// verifies expected size + SHA-256 checksum, and atomically moves it into
  /// place only after validation succeeds.
  Future<File> downloadAndVerifyApk({
    required AppRelease release,
    required CancelToken cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    final normalizedPath = normalizeObjectPath(release.apkStoragePath);
    if (!AppRelease.isValidStoragePath(normalizedPath)) {
      throw AppUpdateDownloadException(
        kind: AppUpdateErrorKind.invalidMetadata,
        userMessage: 'The update metadata is invalid. Please try again later.',
        releaseId: release.id,
        versionCode: release.versionCode,
        bucket: releasesBucket,
        objectPath: normalizedPath,
      );
    }
    if (!AppRelease.isValidSha256(release.apkSha256)) {
      throw AppUpdateDownloadException(
        kind: AppUpdateErrorKind.invalidMetadata,
        userMessage: 'The update checksum metadata is invalid.',
        releaseId: release.id,
        versionCode: release.versionCode,
        bucket: releasesBucket,
        objectPath: normalizedPath,
      );
    }

    final updatesDir = await _resolveUpdatesDir();
    final finalPath =
        p.join(updatesDir.path, 'miee-v${release.versionCode}.apk');
    final tempPath = '$finalPath.part';
    final finalFile = File(finalPath);
    final tempFile = File(tempPath);

    // Reuse already-downloaded APK if its size and SHA-256 still match.
    if (await finalFile.exists()) {
      final existingLength = await finalFile.length();
      if (existingLength == release.fileSize) {
        final existingHash = await computeFileSha256(finalFile);
        if (existingHash == release.apkSha256.toLowerCase()) {
          onProgress?.call(existingLength, existingLength);
          return finalFile;
        }
      }
      await _safeDelete(finalFile);
    }

    await _safeDelete(tempFile);

    final signedUrl = await resolveSignedDownloadUrl(
      normalizedPath,
      releaseId: release.id,
      versionCode: release.versionCode,
    );
    final parsedUri = Uri.tryParse(signedUrl);
    if (parsedUri == null ||
        (parsedUri.scheme != 'https' && parsedUri.scheme != 'http')) {
      throw AppUpdateDownloadException(
        kind: AppUpdateErrorKind.invalidMetadata,
        userMessage: 'Resolved APK download URL is invalid.',
        releaseId: release.id,
        versionCode: release.versionCode,
        bucket: releasesBucket,
        objectPath: normalizedPath,
      );
    }

    try {
      await _dio.download(
        signedUrl,
        tempPath,
        cancelToken: cancelToken,
        deleteOnError: true,
        onReceiveProgress: (received, total) {
          final effectiveTotal = total > 0 ? total : release.fileSize;
          onProgress?.call(received, effectiveTotal);
        },
      );

      if (!await tempFile.exists()) {
        throw const FileSystemException('Downloaded APK file is missing.');
      }

      final actualSize = await tempFile.length();
      if (actualSize != release.fileSize) {
        await _safeDelete(tempFile);
        throw AppUpdateDownloadException(
          kind: AppUpdateErrorKind.sizeMismatch,
          userMessage:
              'APK file size mismatch (expected ${release.fileSize} bytes, got $actualSize bytes).',
          releaseId: release.id,
          versionCode: release.versionCode,
          bucket: releasesBucket,
          objectPath: normalizedPath,
        );
      }

      final actualSha256 = await computeFileSha256(tempFile);
      if (actualSha256 != release.apkSha256.toLowerCase()) {
        await _safeDelete(tempFile);
        throw AppUpdateDownloadException(
          kind: AppUpdateErrorKind.checksumMismatch,
          userMessage:
              'APK checksum verification failed (file may be corrupted or tampered).',
          releaseId: release.id,
          versionCode: release.versionCode,
          bucket: releasesBucket,
          objectPath: normalizedPath,
        );
      }

      if (await finalFile.exists()) {
        await _safeDelete(finalFile);
      }
      return await tempFile.rename(finalPath);
    } on DioException catch (e) {
      await _safeDelete(tempFile);
      if (e.type == DioExceptionType.cancel) rethrow;
      final status = e.response?.statusCode;
      if (status == 404) {
        throw AppUpdateDownloadException(
          kind: AppUpdateErrorKind.notFound,
          userMessage:
              'The update file could not be found. Please try again later.',
          releaseId: release.id,
          versionCode: release.versionCode,
          bucket: releasesBucket,
          objectPath: normalizedPath,
        );
      }
      if (status == 403 || status == 401) {
        throw AppUpdateDownloadException(
          kind: AppUpdateErrorKind.expiredUrl,
          userMessage:
              'The update download link expired. Tap Retry update to try again.',
          releaseId: release.id,
          versionCode: release.versionCode,
          bucket: releasesBucket,
          objectPath: normalizedPath,
        );
      }
      rethrow;
    } catch (_) {
      await _safeDelete(tempFile);
      rethrow;
    }
  }

  /// Computes lowercase hex SHA-256 of [file] using streaming I/O so large
  /// APKs never blow up Dart heap memory.
  static Future<String> computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
