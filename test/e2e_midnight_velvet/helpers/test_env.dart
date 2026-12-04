import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';

import 'package:Miee/core/storage/adapters/history_entry.dart';
import 'package:Miee/core/storage/adapters/playback_history_entry.dart';
import 'package:Miee/core/storage/adapters/playlist_hive_model.dart';
import 'package:Miee/core/storage/adapters/queue_snapshot.dart';
import 'package:Miee/core/storage/adapters/track_hive_model.dart';
import 'package:Miee/core/storage/hive_boxes.dart';

/// Valid 68-byte 1x1 transparent PNG image returned by [TestHttpOverrides].
const List<int> kTransparentPngBytes = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

/// Intercepts all `dart:io` [HttpClient] requests during tests and returns a
/// deterministic 200 OK 1x1 PNG so image widgets never touch the network.
class TestHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _FakeHttpClient();
  }
}

class _FakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Duration? connectionTimeout;

  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  int? maxConnectionsPerHost;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeHttpClientRequest(url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  final Uri uri;

  _FakeHttpClientRequest(this.uri);

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => kTransparentPngBytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(kTransparentPngBytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

const List<String> _kMockChannelNames = <String>[
  'plugins.flutter.io/path_provider',
  'plugins.flutter.io/path_provider_windows',
  'plugins.flutter.io/path_provider_macos',
  'plugins.flutter.io/path_provider_android',
  'flutter.baseflow.com/permissions/methods',
  'com.ryanheise.just_audio.methods',
  'com.ryanheise.audio_session',
  'com.ryanheise.audio_service',
  'com.example.miee/widget',
  'com.example.miee/music_drop',
  'miee/widget_sync',
  'plugins.flutter.io/shared_preferences',
  'dev.fluttercommunity.plus/connectivity',
  'com.lucasjosino.on_audio_query',
];

/// Environment handle created by [initTestEnv] for clean per-test teardown.
class TestEnvironment {
  final Directory tempDir;
  final HttpOverrides? previousHttpOverrides;

  const TestEnvironment({
    required this.tempDir,
    required this.previousHttpOverrides,
  });
}

/// Captures an in-memory snapshot of all currently open [HiveBoxes] so a
/// test can simulate closing and cold-restarting the app without `dart:io`
/// file-lock deadlocks inside `FakeAsync`.
Map<String, Map<dynamic, dynamic>> snapshotHiveBoxes() {
  final snapshot = <String, Map<dynamic, dynamic>>{};
  const boxNames = <String>[
    HiveBoxes.favorites,
    HiveBoxes.playlists,
    HiveBoxes.recentlyPlayed,
    HiveBoxes.mostPlayed,
    HiveBoxes.playbackHistory,
    HiveBoxes.queueState,
    HiveBoxes.searchHistory,
    HiveBoxes.preferences,
    HiveBoxes.profile,
    HiveBoxes.offlineQueue,
    HiveBoxes.dailyMixes,
    HiveBoxes.artworkCache,
  ];
  for (final name in boxNames) {
    if (Hive.isBoxOpen(name)) {
      final box = Hive.box<dynamic>(name);
      snapshot[name] = Map<dynamic, dynamic>.from(box.toMap());
    }
  }
  return snapshot;
}

/// Initializes an isolated, offline, deterministic widget test environment:
/// - Disables runtime Google Fonts fetching
/// - Installs [TestHttpOverrides] for 1x1 PNG responses
/// - Closes any previously open Hive boxes (preventing multi-pump leaks) and
///   initializes fresh in-memory Hive boxes (optionally restoring
///   [restoredHiveSnapshot] for simulated cold-restart persistence tests)
/// - Mocks native plugin [MethodChannel]s
/// - Sets [debugDefaultTargetPlatformOverride] and viewport dimensions
/// - Registers `addTearDown` to restore every global and clean up temp files.
///
/// NOTE: Always wrap calls in [expectZeroLayoutErrors] (or reset
/// `debugDefaultTargetPlatformOverride = null` in a `finally` block) so
/// platform overrides reset before `TestWidgetsFlutterBinding._verifyInvariants`.
Future<TestEnvironment> initTestEnv(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.windows,
  Size viewport = const Size(1280, 720),
  Map<String, Map<dynamic, dynamic>>? restoredHiveSnapshot,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;

  final previousOverrides = HttpOverrides.current;
  HttpOverrides.global = TestHttpOverrides();

  debugDefaultTargetPlatformOverride = platform;
  setViewport(tester, viewport);

  final tempDir = Directory.systemTemp.createTempSync('miee_e2e_');
  final hiveDir = Directory('${tempDir.path}${Platform.pathSeparator}hive')
    ..createSync(recursive: true);
  final docsDir = Directory('${tempDir.path}${Platform.pathSeparator}docs')
    ..createSync(recursive: true);
  final tmpSubDir = Directory('${tempDir.path}${Platform.pathSeparator}tmp')
    ..createSync(recursive: true);
  final supportDir =
      Directory('${tempDir.path}${Platform.pathSeparator}support')
        ..createSync(recursive: true);

  await tester.runAsync(() async {
    try {
      await Hive.close();
    } catch (_) {}
    _registerHiveAdapters();
    Hive.init(hiveDir.path);
    await _openAllHiveBoxes();
    if (restoredHiveSnapshot != null) {
      await _restoreHiveSnapshot(restoredHiveSnapshot);
    }
    await _prepareAssetCache();
  });

  _installMethodChannelMocks(
    docsDir: docsDir,
    tmpDir: tmpSubDir,
    supportDir: supportDir,
  );
  _installFakeFontAssetBundle();
  await tester.runAsync(() async {
    await _preloadGoogleFonts();
  });

  final env = TestEnvironment(
    tempDir: tempDir,
    previousHttpOverrides: previousOverrides,
  );

  addTearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    HttpOverrides.global = env.previousHttpOverrides;
    _clearMethodChannelMocks();
    _clearFakeFontAssetBundle();
    await tester.runAsync(() async {
      try {
        await Hive.close();
      } catch (_) {
        // Ignore already-closed Hive errors during teardown.
      }
      try {
        if (env.tempDir.existsSync()) {
          env.tempDir.deleteSync(recursive: true);
        }
      } catch (_) {
        // Best-effort temp dir cleanup on Windows file locks.
      }
    });
  });

  return env;
}

/// Closes open Hive boxes and unmounts the widget tree cleanly between
/// simulated app restarts in persistence tests.
Future<void> closeMieeAppForRestart(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.runAsync(() async {
    try {
      await Hive.close();
    } catch (_) {}
  });
}

/// Updates the virtual test window size with 1.0 DPR.
void setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
}

void _registerHiveAdapters() {
  if (!Hive.isAdapterRegistered(1)) {
    Hive.registerAdapter(TrackHiveModelAdapter());
  }
  if (!Hive.isAdapterRegistered(2)) {
    Hive.registerAdapter(PlaylistHiveModelAdapter());
  }
  if (!Hive.isAdapterRegistered(3)) {
    Hive.registerAdapter(HistoryEntryAdapter());
  }
  if (!Hive.isAdapterRegistered(4)) {
    Hive.registerAdapter(PlaybackHistoryEntryAdapter());
  }
  if (!Hive.isAdapterRegistered(5)) {
    Hive.registerAdapter(QueueSnapshotAdapter());
  }
}

Future<void> _openAllHiveBoxes() async {
  await Future.wait<void>([
    _openBox<TrackHiveModel>(HiveBoxes.favorites),
    _openBox<PlaylistHiveModel>(HiveBoxes.playlists),
    _openBox<HistoryEntry>(HiveBoxes.recentlyPlayed),
    _openBox<int>(HiveBoxes.mostPlayed),
    _openBox<PlaybackHistoryEntry>(HiveBoxes.playbackHistory),
    _openBox<QueueSnapshot>(HiveBoxes.queueState),
    _openBox<String>(HiveBoxes.searchHistory),
    _openBox<dynamic>(HiveBoxes.preferences),
    _openBox<dynamic>(HiveBoxes.profile),
    _openBox<dynamic>(HiveBoxes.offlineQueue),
    _openBox<dynamic>(HiveBoxes.dailyMixes),
    _openBox<dynamic>(HiveBoxes.artworkCache),
  ]);
}

Future<void> _openBox<T>(String name) async {
  if (Hive.isBoxOpen(name)) {
    await Hive.box<T>(name).close();
  }
  await Hive.openBox<T>(name, bytes: Uint8List(0));
}

Future<void> _restoreHiveSnapshot(
  Map<String, Map<dynamic, dynamic>> snapshot,
) async {
  Future<void> restoreTyped<T>(String name) async {
    final entries = snapshot[name];
    if (entries == null || entries.isEmpty) return;
    final box = Hive.box<T>(name);
    for (final entry in entries.entries) {
      if (entry.value is T) {
        await box.put(entry.key, entry.value as T);
      }
    }
  }

  await restoreTyped<TrackHiveModel>(HiveBoxes.favorites);
  await restoreTyped<PlaylistHiveModel>(HiveBoxes.playlists);
  await restoreTyped<HistoryEntry>(HiveBoxes.recentlyPlayed);
  await restoreTyped<int>(HiveBoxes.mostPlayed);
  await restoreTyped<PlaybackHistoryEntry>(HiveBoxes.playbackHistory);
  await restoreTyped<QueueSnapshot>(HiveBoxes.queueState);
  await restoreTyped<String>(HiveBoxes.searchHistory);
  await restoreTyped<dynamic>(HiveBoxes.preferences);
  await restoreTyped<dynamic>(HiveBoxes.profile);
  await restoreTyped<dynamic>(HiveBoxes.offlineQueue);
  await restoreTyped<dynamic>(HiveBoxes.dailyMixes);
  await restoreTyped<dynamic>(HiveBoxes.artworkCache);
}

void _installMethodChannelMocks({
  required Directory docsDir,
  required Directory tmpDir,
  required Directory supportDir,
}) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  for (final name in _kMockChannelNames) {
    final channel = MethodChannel(name);
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      if (name.startsWith('plugins.flutter.io/path_provider')) {
        if (call.method == 'getTemporaryDirectory') {
          return tmpDir.path;
        }
        if (call.method == 'getApplicationSupportDirectory') {
          return supportDir.path;
        }
        if (call.method == 'getApplicationDocumentsDirectory' ||
            call.method == 'getDownloadsDirectory') {
          return docsDir.path;
        }
        return <String>[docsDir.path];
      }
      if (name == 'flutter.baseflow.com/permissions/methods') {
        if (call.method == 'checkPermissionStatus' ||
            call.method == 'checkServiceStatus') {
          return 1;
        }
        if (call.method == 'requestPermissions') {
          return <int, int>{1: 1, 33: 1};
        }
        return 1;
      }
      if (name == 'plugins.flutter.io/shared_preferences') {
        if (call.method == 'getAll') {
          return <String, Object>{};
        }
        return true;
      }
      if (name == 'dev.fluttercommunity.plus/connectivity') {
        return <String>['none'];
      }
      if (name == 'com.lucasjosino.on_audio_query') {
        return <dynamic>[];
      }
      if (name == 'com.ryanheise.just_audio.methods') {
        return <String, dynamic>{};
      }
      if (name == 'com.example.miee/music_drop') {
        switch (call.method) {
          case 'isSupported':
            return true;
          case 'checkPermissions':
            return <String, dynamic>{
              'granted': true,
              'missing': <String>[],
              'bluetoothEnabled': true,
              'locationEnabled': true,
            };
          case 'isBackgroundServiceRunning':
            return false;
          case 'areNotificationsEnabled':
            return true;
          case 'getRecoveredTransfers':
            return <dynamic>[];
          case 'checkNfcStatus':
            return 'enabled';
          case 'requestPermissions':
          case 'startAdvertising':
          case 'stopAdvertising':
          case 'startDiscovery':
          case 'stopDiscovery':
          case 'connect':
          case 'acceptConnection':
          case 'rejectConnection':
          case 'disconnect':
            return true;
          default:
            return null;
        }
      }
      return null;
    });
  }

  messenger.setMockMessageHandler(
    'com.example.miee/music_drop_events',
    (ByteData? message) async {
      if (message == null) return null;
      final call = const StandardMethodCodec().decodeMethodCall(message);
      if (call.method == 'listen' || call.method == 'cancel') {
        return const StandardMethodCodec().encodeSuccessEnvelope(null);
      }
      return null;
    },
  );
}

void _clearMethodChannelMocks() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final name in _kMockChannelNames) {
    messenger.setMockMethodCallHandler(MethodChannel(name), null);
  }
  messenger.setMockMessageHandler('com.example.miee/music_drop_events', null);
}

const List<String> _kFontFamilies = <String>[
  'Caveat',
  'Geist',
  'GeistMono',
  'Inter',
  'JetBrainsMono',
  'Newsreader',
  'Outfit',
  'PlayfairDisplay',
  'PlusJakartaSans',
  'Roboto',
];

const List<String> _kFontVariants = <String>[
  'Thin',
  'ThinItalic',
  'ExtraLight',
  'ExtraLightItalic',
  'Light',
  'LightItalic',
  'Regular',
  'Italic',
  'Medium',
  'MediumItalic',
  'SemiBold',
  'SemiBoldItalic',
  'Bold',
  'BoldItalic',
  'ExtraBold',
  'ExtraBoldItalic',
  'Black',
  'BlackItalic',
];

ByteData? _cachedMergedAssetManifest;
ByteData? _cachedFallbackFontBytes;
final Map<String, ByteData> _realAssetCache = <String, ByteData>{};

ByteData _loadFallbackFontBytes() {
  if (_cachedFallbackFontBytes != null) return _cachedFallbackFontBytes!;
  try {
    // Locate Flutter SDK's bundled Roboto TTFs relative to flutter_tester.
    var dir = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 6; i++) {
      final candidate = File(
        '${dir.path}${Platform.pathSeparator}material_fonts${Platform.pathSeparator}roboto-regular.ttf',
      );
      if (candidate.existsSync()) {
        final bytes = candidate.readAsBytesSync();
        _cachedFallbackFontBytes = ByteData.sublistView(bytes);
        return _cachedFallbackFontBytes!;
      }
      final binCandidate = File(
        '${dir.path}${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}roboto-regular.ttf',
      );
      if (binCandidate.existsSync()) {
        final bytes = binCandidate.readAsBytesSync();
        _cachedFallbackFontBytes = ByteData.sublistView(bytes);
        return _cachedFallbackFontBytes!;
      }
      if (dir.parent.path == dir.path) break;
      dir = dir.parent;
    }
  } catch (_) {}
  _cachedFallbackFontBytes = ByteData(0);
  return _cachedFallbackFontBytes!;
}

Future<void> _prepareAssetCache() async {
  _loadFallbackFontBytes();
  if (_cachedMergedAssetManifest != null) return;

  final Map<Object?, Object?> manifestMap = <Object?, Object?>{};
  try {
    final rawManifest = await rootBundle.load('AssetManifest.bin');
    final decoded = const StandardMessageCodec().decodeMessage(rawManifest);
    if (decoded is Map<Object?, Object?>) {
      manifestMap.addAll(decoded);
      for (final entry in decoded.entries) {
        final key = entry.key;
        if (key is String && !_realAssetCache.containsKey(key)) {
          try {
            _realAssetCache[key] = await rootBundle.load(key);
          } catch (_) {}
        }
        final variants = entry.value;
        if (variants is List<Object?>) {
          for (final v in variants) {
            if (v is Map<Object?, Object?>) {
              final assetPath = v['asset'];
              if (assetPath is String && !_realAssetCache.containsKey(assetPath)) {
                try {
                  _realAssetCache[assetPath] = await rootBundle.load(assetPath);
                } catch (_) {}
              }
            }
          }
        }
      }
    }
  } catch (_) {
    // AssetManifest.bin unavailable in minimal test env; proceed with synthetic entries.
  }

  for (final family in _kFontFamilies) {
    for (final variant in _kFontVariants) {
      final assetKey = 'assets/google_fonts/$family-$variant.ttf';
      manifestMap.putIfAbsent(
        assetKey,
        () => <Map<String, Object>>[
          <String, Object>{'asset': assetKey},
        ],
      );
    }
  }

  _cachedMergedAssetManifest =
      const StandardMessageCodec().encodeMessage(manifestMap);
  rootBundle.clear();
}

void _installFakeFontAssetBundle() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMessageHandler('flutter/assets', (ByteData? message) async {
    if (message == null) return null;
    final key = utf8.decode(
      message.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes),
    );
    if (key == 'AssetManifest.bin') {
      return _cachedMergedAssetManifest;
    }
    if (key.startsWith('assets/google_fonts/') && key.endsWith('.ttf')) {
      return _loadFallbackFontBytes();
    }
    final cached = _realAssetCache[key];
    if (cached != null) {
      return cached;
    }
    return null;
  });
}

void _clearFakeFontAssetBundle() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('flutter/assets', null);
}

bool _fontsPreloaded = false;

Future<void> _preloadGoogleFonts() async {
  if (_fontsPreloaded) return;
  const weights = <FontWeight>[
    FontWeight.w300,
    FontWeight.w400,
    FontWeight.w500,
    FontWeight.w600,
    FontWeight.w700,
    FontWeight.w800,
  ];
  for (final w in weights) {
    GoogleFonts.inter(fontWeight: w);
    GoogleFonts.plusJakartaSans(fontWeight: w);
    GoogleFonts.outfit(fontWeight: w);
    GoogleFonts.newsreader(fontWeight: w);
    GoogleFonts.jetBrainsMono(fontWeight: w);
    GoogleFonts.geist(fontWeight: w);
    GoogleFonts.geistMono(fontWeight: w);
    GoogleFonts.playfairDisplay(fontWeight: w);
    GoogleFonts.roboto(fontWeight: w);
  }
  GoogleFonts.caveat(fontWeight: FontWeight.w400);
  GoogleFonts.caveat(fontWeight: FontWeight.w700);
  await GoogleFonts.pendingFonts();
  _fontsPreloaded = true;
}

/// Runs [body] while capturing [FlutterError.onError] and asserts zero
/// layout, overflow, missing-plugin, Hive, or network-image exceptions occur.
Future<void> expectZeroLayoutErrors(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  final captured = <String>[];
  final originalHandler = FlutterError.onError;

  FlutterError.onError = (FlutterErrorDetails details) {
    String msg;
    try {
      msg = details.exceptionAsString();
    } catch (_) {
      msg = details.exception.toString();
    }
    final isLayoutOrInfraFailure =
        msg.contains('RenderFlex overflowed') ||
        msg.contains('BoxConstraints') ||
        msg.contains('RenderBox was not laid out') ||
        msg.contains('MissingPluginException') ||
        msg.contains('HiveError') ||
        msg.contains('NetworkImageLoadException') ||
        msg.contains('CircularDependencyError');
    if (isLayoutOrInfraFailure) {
      final full = details.toString().split('\n').take(16).join('\n');
      captured.add(full);
    } else {
      originalHandler?.call(details);
    }
  };

  try {
    await body();
    final pendingException = tester.takeException();
    if (pendingException != null) {
      fail('Uncaught widget exception during test: $pendingException');
    }
  } finally {
    FlutterError.onError = originalHandler;
    debugDefaultTargetPlatformOverride = null;
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
  }

  expect(
    captured,
    isEmpty,
    reason: captured.isEmpty
        ? null
        : 'Layout/infra errors captured:\n${captured.join('\n---\n')}',
  );
}
