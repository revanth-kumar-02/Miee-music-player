import 'dart:convert';

/// Strictly validated metadata for a published Miee Android release.
class AppRelease {
  final String id;
  final String versionName;
  final int versionCode;
  final String apkStoragePath;
  final List<String> releaseNotes;
  final bool isActive;
  final bool isMandatory;
  final int minimumSupportedVersion;
  final String apkSha256;
  final int fileSize;
  final DateTime? createdAt;
  final DateTime? publishedAt;

  const AppRelease({
    required this.id,
    required this.versionName,
    required this.versionCode,
    required this.apkStoragePath,
    required this.releaseNotes,
    required this.isActive,
    required this.isMandatory,
    required this.minimumSupportedVersion,
    required this.apkSha256,
    required this.fileSize,
    this.createdAt,
    this.publishedAt,
  });

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _safeStoragePathPattern =
      RegExp(r'^releases/[A-Za-z0-9._-]+\.apk$');
  static const int maxAllowedFileSizeBytes = 209715200; // 200 MB

  /// Validates that [path] is a safe relative Supabase Storage path inside
  /// `releases/` with no traversal or arbitrary URL scheme.
  static bool isValidStoragePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.contains('..') ||
        trimmed.contains('\\') ||
        trimmed.contains('://') ||
        trimmed.startsWith('/')) {
      return false;
    }
    return _safeStoragePathPattern.hasMatch(trimmed);
  }

  static bool isValidSha256(String hash) =>
      _sha256Pattern.hasMatch(hash.trim());

  /// Parses and strictly validates release JSON from Supabase or local cache.
  /// Returns `null` if any required security or version constraint fails.
  static AppRelease? tryFromJson(Map<String, dynamic> json) {
    try {
      final id = (json['id'] as String?)?.trim() ?? '';
      final versionName = (json['version_name'] as String?)?.trim() ?? '';
      final versionCode = _parsePositiveInt(json['version_code']);
      final apkStoragePath =
          (json['apk_storage_path'] as String?)?.trim() ?? '';
      final isActive = json['is_active'] is bool ? json['is_active'] as bool : false;
      final isMandatory =
          json['is_mandatory'] is bool ? json['is_mandatory'] as bool : false;
      final minSupported =
          _parsePositiveInt(json['minimum_supported_version']) ?? 1;
      final apkSha256 =
          (json['apk_sha256'] as String?)?.trim().toLowerCase() ?? '';
      final fileSize = _parsePositiveInt(json['file_size']);

      if (id.isEmpty ||
          versionName.isEmpty ||
          versionCode == null ||
          !isValidStoragePath(apkStoragePath) ||
          !isValidSha256(apkSha256) ||
          fileSize == null ||
          fileSize > maxAllowedFileSizeBytes ||
          minSupported > versionCode) {
        return null;
      }

      final notesRaw = json['release_notes'];
      final releaseNotes = <String>[];
      if (notesRaw is List) {
        for (final entry in notesRaw) {
          final text = entry?.toString().trim() ?? '';
          if (text.isNotEmpty) releaseNotes.add(text);
        }
      } else if (notesRaw is String && notesRaw.trim().isNotEmpty) {
        final decoded = _tryDecodeStringList(notesRaw);
        if (decoded != null) {
          releaseNotes.addAll(decoded);
        } else {
          releaseNotes.addAll(
            notesRaw
                .split('\n')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty),
          );
        }
      }

      return AppRelease(
        id: id,
        versionName: versionName,
        versionCode: versionCode,
        apkStoragePath: apkStoragePath,
        releaseNotes: releaseNotes,
        isActive: isActive,
        isMandatory: isMandatory,
        minimumSupportedVersion: minSupported,
        apkSha256: apkSha256,
        fileSize: fileSize,
        createdAt: _parseDateTime(json['created_at']),
        publishedAt: _parseDateTime(json['published_at']),
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'version_name': versionName,
        'version_code': versionCode,
        'apk_storage_path': apkStoragePath,
        'release_notes': releaseNotes,
        'is_active': isActive,
        'is_mandatory': isMandatory,
        'minimum_supported_version': minimumSupportedVersion,
        'apk_sha256': apkSha256,
        'file_size': fileSize,
        'created_at': createdAt?.toIso8601String(),
        'published_at': publishedAt?.toIso8601String(),
      };

  static int? _parsePositiveInt(Object? value) {
    if (value is int && value > 0) return value;
    if (value is num && value > 0 && value == value.truncateToDouble()) {
      return value.toInt();
    }
    if (value is String) {
      final parsed = int.tryParse(value.trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }

  static DateTime? _parseDateTime(Object? value) {
    if (value is DateTime) return value;
    if (value is String && value.trim().isNotEmpty) {
      return DateTime.tryParse(value.trim());
    }
    return null;
  }

  static List<String>? _tryDecodeStringList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return null;
  }
}

/// Currently installed Android/app version information.
class AppVersionInfo {
  final String versionName;
  final int versionCode;
  final String packageName;

  const AppVersionInfo({
    required this.versionName,
    required this.versionCode,
    required this.packageName,
  });
}

/// Comparison result strictly driven by integer `versionCode`.
enum UpdateAvailability {
  upToDate,
  optionalUpdate,
  mandatoryUpdate,
  blockedBelowMinimum,
}

/// Evaluates whether [release] requires an update relative to
/// [installedVersionCode]. Never compares version-name strings.
UpdateAvailability evaluateUpdateAvailability({
  required int installedVersionCode,
  required AppRelease? release,
}) {
  if (release == null || !release.isActive) {
    return UpdateAvailability.upToDate;
  }
  if (release.versionCode <= installedVersionCode) {
    return UpdateAvailability.upToDate;
  }
  if (installedVersionCode < release.minimumSupportedVersion) {
    return UpdateAvailability.blockedBelowMinimum;
  }
  if (release.isMandatory) {
    return UpdateAvailability.mandatoryUpdate;
  }
  return UpdateAvailability.optionalUpdate;
}

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  permissionRequired,
  readyToInstall,
  installerLaunched,
  error,
}

class AppUpdateState {
  final UpdateStatus status;
  final UpdateAvailability availability;
  final AppVersionInfo? installedVersion;
  final AppRelease? latestRelease;
  final int? dismissedVersionCode;
  final double downloadProgress; // 0.0 - 1.0
  final int receivedBytes;
  final int totalBytes;
  final String? downloadedApkPath;
  final String? errorMessage;
  final bool checkedThisSession;

  const AppUpdateState({
    this.status = UpdateStatus.idle,
    this.availability = UpdateAvailability.upToDate,
    this.installedVersion,
    this.latestRelease,
    this.dismissedVersionCode,
    this.downloadProgress = 0.0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.downloadedApkPath,
    this.errorMessage,
    this.checkedThisSession = false,
  });

  bool get hasUpdate =>
      latestRelease != null && availability != UpdateAvailability.upToDate;

  bool get isMandatory =>
      availability == UpdateAvailability.mandatoryUpdate ||
      availability == UpdateAvailability.blockedBelowMinimum;

  bool get isBlockedBelowMinimum =>
      availability == UpdateAvailability.blockedBelowMinimum;

  bool get isDismissedForCurrentRelease =>
      !isMandatory &&
      latestRelease != null &&
      dismissedVersionCode == latestRelease!.versionCode;

  /// Whether the non-blocking update card should be shown on Home / main UI.
  bool get shouldShowUpdateCard =>
      hasUpdate &&
      !isBlockedBelowMinimum &&
      !isDismissedForCurrentRelease &&
      status != UpdateStatus.upToDate;

  AppUpdateState copyWith({
    UpdateStatus? status,
    UpdateAvailability? availability,
    AppVersionInfo? installedVersion,
    AppRelease? latestRelease,
    bool clearLatestRelease = false,
    int? dismissedVersionCode,
    bool clearDismissed = false,
    double? downloadProgress,
    int? receivedBytes,
    int? totalBytes,
    String? downloadedApkPath,
    bool clearDownloadedApkPath = false,
    String? errorMessage,
    bool clearError = false,
    bool? checkedThisSession,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      availability: availability ?? this.availability,
      installedVersion: installedVersion ?? this.installedVersion,
      latestRelease:
          clearLatestRelease ? null : (latestRelease ?? this.latestRelease),
      dismissedVersionCode: clearDismissed
          ? null
          : (dismissedVersionCode ?? this.dismissedVersionCode),
      downloadProgress: downloadProgress ?? this.downloadProgress,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedApkPath: clearDownloadedApkPath
          ? null
          : (downloadedApkPath ?? this.downloadedApkPath),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      checkedThisSession: checkedThisSession ?? this.checkedThisSession,
    );
  }
}
