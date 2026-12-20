import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/app_release.dart';

class ApkVerificationResult {
  final bool valid;
  final String code;
  final String? message;

  const ApkVerificationResult({
    required this.valid,
    required this.code,
    this.message,
  });
}

class ApkInstallResult {
  final bool launched;
  final String code;
  final String message;

  const ApkInstallResult({
    required this.launched,
    required this.code,
    required this.message,
  });
}

/// Platform bridge to `AppUpdateInstaller.kt` (`app.miee.music/app_update`).
class AppUpdatePlatformBridge {
  static const MethodChannel _channel =
      MethodChannel('app.miee.music/app_update');

  /// Fallback version mirroring `pubspec.yaml` (`3.0.0+3`) for non-Android
  /// platforms or test environments without the native channel.
  static const AppVersionInfo fallbackVersion = AppVersionInfo(
    versionName: '3.0.0',
    versionCode: 3,
    packageName: 'app.miee.music',
  );

  bool get isAndroidSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<AppVersionInfo> getAppVersion() async {
    if (!isAndroidSupported) return fallbackVersion;
    try {
      final map =
          await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      if (map == null) return fallbackVersion;
      final code = map['versionCode'];
      final name = map['versionName'] as String? ?? fallbackVersion.versionName;
      final pkg = map['packageName'] as String? ?? fallbackVersion.packageName;
      if (code is int && code > 0) {
        return AppVersionInfo(
          versionName: name,
          versionCode: code,
          packageName: pkg,
        );
      }
      return fallbackVersion;
    } catch (_) {
      return fallbackVersion;
    }
  }

  Future<bool> canRequestPackageInstalls() async {
    if (!isAndroidSupported) return false;
    try {
      return await _channel
              .invokeMethod<bool>('canRequestPackageInstalls') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openInstallPermissionSettings() async {
    if (!isAndroidSupported) return false;
    try {
      return await _channel
              .invokeMethod<bool>('openInstallPermissionSettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<ApkVerificationResult> verifyApk(String apkPath) async {
    if (!isAndroidSupported) {
      return const ApkVerificationResult(
        valid: false,
        code: 'UNSUPPORTED_PLATFORM',
        message: 'APK installation is only supported on Android.',
      );
    }
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'verifyApk',
        {'path': apkPath},
      );
      return ApkVerificationResult(
        valid: map?['valid'] == true,
        code: (map?['code'] as String?) ?? 'VERIFY_ERROR',
        message: map?['message'] as String?,
      );
    } catch (e) {
      return ApkVerificationResult(
        valid: false,
        code: 'VERIFY_ERROR',
        message: e.toString(),
      );
    }
  }

  Future<ApkInstallResult> installApk(String apkPath) async {
    if (!isAndroidSupported) {
      return const ApkInstallResult(
        launched: false,
        code: 'UNSUPPORTED_PLATFORM',
        message: 'APK installation is only supported on Android.',
      );
    }
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'installApk',
        {'path': apkPath},
      );
      return ApkInstallResult(
        launched: map?['launched'] == true,
        code: (map?['code'] as String?) ?? 'INSTALL_ERROR',
        message:
            (map?['message'] as String?) ?? 'Unable to open Android installer.',
      );
    } catch (e) {
      return ApkInstallResult(
        launched: false,
        code: 'INSTALL_ERROR',
        message: e.toString(),
      );
    }
  }
}
