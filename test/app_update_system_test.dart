import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/updates/data/app_update_platform_bridge.dart';
import 'package:Miee/features/updates/data/app_update_repository.dart';
import 'package:Miee/features/updates/domain/app_release.dart';
import 'package:Miee/features/updates/presentation/widgets/app_update_card.dart';
import 'package:Miee/features/updates/providers/app_update_providers.dart';

String _sha256(List<int> bytes) => sha256.convert(bytes).toString().toLowerCase();

AppRelease _release({
  String id = 'rel-4',
  String versionName = '3.1.0',
  int versionCode = 4,
  String storagePath = 'releases/miee-v3.1.0-b4.apk',
  bool isActive = true,
  bool isMandatory = false,
  int minimumSupportedVersion = 1,
  List<String> notes = const ['Bug fixes', 'Faster playback'],
  String? sha,
  int fileSize = 16,
}) {
  return AppRelease(
    id: id,
    versionName: versionName,
    versionCode: versionCode,
    apkStoragePath: storagePath,
    releaseNotes: notes,
    isActive: isActive,
    isMandatory: isMandatory,
    minimumSupportedVersion: minimumSupportedVersion,
    apkSha256: sha ?? _sha256(List<int>.filled(fileSize, 7)),
    fileSize: fileSize,
  );
}

class _FakeBridge extends AppUpdatePlatformBridge {
  AppVersionInfo version = const AppVersionInfo(
    versionName: '3.0.0',
    versionCode: 3,
    packageName: 'app.miee.music',
  );
  bool canInstall = true;
  ApkVerificationResult verifyResult = const ApkVerificationResult(
    valid: true,
    code: 'VERIFIED',
  );
  ApkInstallResult installResult = const ApkInstallResult(
    launched: true,
    code: 'INSTALLER_LAUNCHED',
    message: 'Android package installer opened.',
  );
  int installCalls = 0;
  int settingsCalls = 0;

  @override
  bool get isAndroidSupported => true;

  @override
  Future<AppVersionInfo> getAppVersion() async => version;

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<bool> openInstallPermissionSettings() async {
    settingsCalls++;
    return true;
  }

  @override
  Future<ApkVerificationResult> verifyApk(String apkPath) async => verifyResult;

  @override
  Future<ApkInstallResult> installApk(String apkPath) async {
    installCalls++;
    return installResult;
  }
}

class _MockDownloadAdapter implements HttpClientAdapter {
  final Uint8List bytes;
  final bool shouldFail;

  _MockDownloadAdapter({required this.bytes, this.shouldFail = false});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (shouldFail) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'Simulated offline download failure',
      );
    }
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentLengthHeader: [bytes.length.toString()],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _InMemoryUpdateRepository extends AppUpdateRepository {
  int? _dismissedCode;
  AppRelease? _cached;

  _InMemoryUpdateRepository({super.activeReleaseFetcher, super.updatesDirResolver});

  @override
  AppRelease? readCachedRelease({Duration? maxAge}) => _cached;

  @override
  Future<void> cacheRelease(AppRelease release) async {
    _cached = release;
  }

  @override
  Future<void> clearCachedRelease() async {
    _cached = null;
  }

  @override
  int? getDismissedVersionCode() => _dismissedCode;

  @override
  Future<void> saveDismissedVersionCode(int versionCode) async {
    _dismissedCode = versionCode;
  }

  @override
  Future<void> clearDismissedVersionCode() async {
    _dismissedCode = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_update_test_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
  });

  Future<void> clearPrefs() async {
    final box = Hive.box<dynamic>(HiveBoxes.preferences);
    for (final key in box.keys.toList()) {
      await box.delete(key);
    }
  }

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Version detection & validation', () {
    setUp(() => clearPrefs());
    test('compares integer versionCode only, never versionName strings', () {
      // versionName "10.0.0" would compare < "3.0.0" as strings, must be update by code
      final rel = _release(versionName: '10.0.0', versionCode: 10);
      expect(
        evaluateUpdateAvailability(installedVersionCode: 3, release: rel),
        UpdateAvailability.optionalUpdate,
      );
      expect(
        evaluateUpdateAvailability(installedVersionCode: 10, release: rel),
        UpdateAvailability.upToDate,
      );
      expect(
        evaluateUpdateAvailability(installedVersionCode: 12, release: rel),
        UpdateAvailability.upToDate,
      );
    });

    test('distinguishes mandatory and below-minimum-supported releases', () {
      final mandatory = _release(
        versionCode: 5,
        isMandatory: true,
        minimumSupportedVersion: 3,
      );
      expect(
        evaluateUpdateAvailability(installedVersionCode: 3, release: mandatory),
        UpdateAvailability.mandatoryUpdate,
      );
      expect(
        evaluateUpdateAvailability(installedVersionCode: 2, release: mandatory),
        UpdateAvailability.blockedBelowMinimum,
      );
    });

    test('tryFromJson rejects unsafe paths, invalid SHA-256, and inverted min version', () {
      final base = _release().toJson();
      expect(AppRelease.tryFromJson(base), isNotNull);

      expect(
        AppRelease.tryFromJson({
          ...base,
          'apk_storage_path': 'https://evil.example/miee.apk',
        }),
        isNull,
      );
      expect(
        AppRelease.tryFromJson({
          ...base,
          'apk_storage_path': 'releases/../secret.apk',
        }),
        isNull,
      );
      expect(
        AppRelease.tryFromJson({
          ...base,
          'apk_sha256': 'not-a-sha',
        }),
        isNull,
      );
      expect(
        AppRelease.tryFromJson({
          ...base,
          'version_code': 4,
          'minimum_supported_version': 5,
        }),
        isNull,
      );
    });

    test('offline fetch falls back safely without blocking startup', () async {
      final repo = AppUpdateRepository(
        activeReleaseFetcher: () async => null,
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge();
      final notifier = AppUpdateNotifier(repository: repo, bridge: bridge);

      await notifier.checkForUpdates();
      expect(notifier.state.status, UpdateStatus.upToDate);
      expect(notifier.state.hasUpdate, isFalse);
      expect(notifier.state.checkedThisSession, isTrue);
      notifier.dispose();
    });
  });

  group('Dismissal persistence & mandatory enforcement', () {
    setUp(() => clearPrefs());
    test('optional update can be ignored, persists across notifier restart, and reappears for newer build', () async {
      var activeRelease = _release(versionCode: 4, versionName: '3.1.0');
      final repo = AppUpdateRepository(
        activeReleaseFetcher: () async => activeRelease,
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge();

      final n1 = AppUpdateNotifier(repository: repo, bridge: bridge);
      await n1.checkForUpdates();
      expect(n1.state.shouldShowUpdateCard, isTrue);

      await n1.ignoreCurrentUpdate();
      expect(n1.state.shouldShowUpdateCard, isFalse);
      expect(repo.getDismissedVersionCode(), 4);
      n1.dispose();

      // Re-create notifier (simulating next app launch) for same build 4
      final n2 = AppUpdateNotifier(repository: repo, bridge: bridge);
      await n2.checkForUpdates();
      expect(n2.state.shouldShowUpdateCard, isFalse);

      // Newer build 5 arrives -> clears stale dismissal and reappears
      activeRelease = _release(id: 'rel-5', versionCode: 5, versionName: '3.2.0');
      await n2.checkForUpdates(force: true);
      expect(n2.state.shouldShowUpdateCard, isTrue);
      expect(repo.getDismissedVersionCode(), isNull);
      n2.dispose();
    });

    test('mandatory update cannot be ignored', () async {
      final repo = AppUpdateRepository(
        activeReleaseFetcher: () async => _release(
          versionCode: 5,
          isMandatory: true,
          minimumSupportedVersion: 2,
        ),
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge();
      final notifier = AppUpdateNotifier(repository: repo, bridge: bridge);

      await notifier.checkForUpdates();
      await notifier.ignoreCurrentUpdate();
      expect(notifier.state.shouldShowUpdateCard, isTrue);
      expect(repo.getDismissedVersionCode(), isNull);
      notifier.dispose();
    });
  });

  group('APK download, integrity verification & installer launch', () {
    setUp(() => clearPrefs());
    test('downloads, verifies SHA-256, and launches Android installer', () async {
      final payload = Uint8List.fromList(utf8.encode('FAKE-SIGNED-APK-BYTES'));
      final expectedSha = _sha256(payload);
      final release = _release(
        versionCode: 4,
        sha: expectedSha,
        fileSize: payload.length,
      );
      final dio = Dio()..httpClientAdapter = _MockDownloadAdapter(bytes: payload);
      final repo = AppUpdateRepository(
        dio: dio,
        activeReleaseFetcher: () async => release,
        signedApkUrlResolver: (_) async => 'https://example.supabase.co/signed.apk',
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge();
      final notifier = AppUpdateNotifier(repository: repo, bridge: bridge);

      await notifier.checkForUpdates();
      await notifier.downloadAndInstallUpdate();

      expect(notifier.state.status, UpdateStatus.installerLaunched);
      expect(bridge.installCalls, 1);
      expect(File(notifier.state.downloadedApkPath!).existsSync(), isTrue);
      notifier.dispose();
    });

    test('rejects checksum mismatch and deletes corrupted APK', () async {
      final payload = Uint8List.fromList(utf8.encode('TAMPERED-APK-BYTES'));
      final wrongSha = _sha256(utf8.encode('EXPECTED-APK-BYTES'));
      final release = _release(
        versionCode: 4,
        sha: wrongSha,
        fileSize: payload.length,
      );
      final dio = Dio()..httpClientAdapter = _MockDownloadAdapter(bytes: payload);
      final repo = AppUpdateRepository(
        dio: dio,
        activeReleaseFetcher: () async => release,
        signedApkUrlResolver: (_) async => 'https://example.supabase.co/signed.apk',
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge();
      final notifier = AppUpdateNotifier(repository: repo, bridge: bridge);

      await notifier.checkForUpdates();
      await notifier.downloadAndInstallUpdate();

      expect(notifier.state.status, UpdateStatus.error);
      expect(notifier.state.errorMessage, contains('checksum'));
      expect(bridge.installCalls, 0);
      expect(File('${tempDir.path}/miee-v4.apk').existsSync(), isFalse);
      notifier.dispose();
    });

    test('interrupted download reports error and supports retry', () async {
      final payload = Uint8List.fromList(utf8.encode('GOOD-APK-ON-RETRY'));
      final release = _release(
        versionCode: 4,
        sha: _sha256(payload),
        fileSize: payload.length,
      );
      final dio = Dio()
        ..httpClientAdapter = _MockDownloadAdapter(bytes: payload, shouldFail: true);
      final repo = AppUpdateRepository(
        dio: dio,
        activeReleaseFetcher: () async => release,
        signedApkUrlResolver: (_) async => 'https://example.supabase.co/signed.apk',
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge();
      final notifier = AppUpdateNotifier(repository: repo, bridge: bridge);

      await notifier.checkForUpdates();
      await notifier.downloadAndInstallUpdate();
      expect(notifier.state.status, UpdateStatus.error);
      expect(bridge.installCalls, 0);

      dio.httpClientAdapter = _MockDownloadAdapter(bytes: payload);
      await notifier.downloadAndInstallUpdate();
      expect(notifier.state.status, UpdateStatus.installerLaunched);
      expect(bridge.installCalls, 1);
      notifier.dispose();
    });

    test('missing unknown-apps permission pauses at permissionRequired', () async {
      final payload = Uint8List.fromList(utf8.encode('PERM-CHECK-APK'));
      final release = _release(
        versionCode: 4,
        sha: _sha256(payload),
        fileSize: payload.length,
      );
      final dio = Dio()..httpClientAdapter = _MockDownloadAdapter(bytes: payload);
      final repo = AppUpdateRepository(
        dio: dio,
        activeReleaseFetcher: () async => release,
        signedApkUrlResolver: (_) async => 'https://example.supabase.co/signed.apk',
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge()..canInstall = false;
      final notifier = AppUpdateNotifier(repository: repo, bridge: bridge);

      await notifier.checkForUpdates();
      await notifier.downloadAndInstallUpdate();

      expect(notifier.state.status, UpdateStatus.permissionRequired);
      expect(bridge.installCalls, 0);

      bridge.canInstall = true;
      await notifier.launchDownloadedApk();
      expect(notifier.state.status, UpdateStatus.installerLaunched);
      expect(bridge.installCalls, 1);
      notifier.dispose();
    });
  });

  group('Update card widget', () {
    testWidgets('renders optional update card and hides when Ignore is tapped', (tester) async {
      final repo = _InMemoryUpdateRepository(
        activeReleaseFetcher: () async => _release(
          versionName: '3.1.0',
          versionCode: 4,
          notes: const ['Faster startup'],
        ),
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge();
      final container = ProviderContainer(
        overrides: [
          appUpdateRepositoryProvider.overrideWithValue(repo),
          appUpdatePlatformBridgeProvider.overrideWithValue(bridge),
        ],
      );
      addTearDown(container.dispose);

      await container.read(appUpdateProvider.notifier).checkForUpdates();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const Scaffold(body: AppUpdateCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Miee 3.1.0 is ready'), findsOneWidget);
      expect(find.text('Faster startup'), findsOneWidget);
      expect(find.text('Ignore'), findsOneWidget);

      await tester.tap(find.text('Ignore'));
      await tester.pumpAndSettle();

      expect(find.text('Miee 3.1.0 is ready'), findsNothing);
      expect(repo.getDismissedVersionCode(), 4);
    });

    testWidgets('mandatory blocking gate omits Ignore button', (tester) async {
      final repo = _InMemoryUpdateRepository(
        activeReleaseFetcher: () async => _release(
          versionName: '4.0.0',
          versionCode: 6,
          isMandatory: true,
          minimumSupportedVersion: 5,
        ),
        updatesDirResolver: () async => tempDir,
      );
      final bridge = _FakeBridge();
      final container = ProviderContainer(
        overrides: [
          appUpdateRepositoryProvider.overrideWithValue(repo),
          appUpdatePlatformBridgeProvider.overrideWithValue(bridge),
        ],
      );
      addTearDown(container.dispose);

      await container.read(appUpdateProvider.notifier).checkForUpdates();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const MandatoryUpdateGate(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Update required'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);
      expect(find.text('Ignore'), findsNothing);
    });
  });
}
