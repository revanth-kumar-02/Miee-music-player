import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/app/theme/app_theme.dart';
import 'package:Miee/app/theme/theme_provider.dart';
import 'package:Miee/features/updates/data/app_update_platform_bridge.dart';
import 'package:Miee/features/updates/data/app_update_repository.dart';
import 'package:Miee/features/updates/domain/app_release.dart';
import 'package:Miee/features/updates/presentation/widgets/app_update_card.dart';
import 'package:Miee/features/updates/providers/app_update_providers.dart';

class _FakeUpdateNotifier extends AppUpdateNotifier {
  _FakeUpdateNotifier(AppUpdateState initial)
      : super(
          repository: AppUpdateRepository(),
          bridge: AppUpdatePlatformBridge(),
        ) {
    state = initial;
  }

  @override
  Future<void> checkForUpdates({bool force = false}) async {}

  @override
  Future<void> ignoreCurrentUpdate() async {
    final rel = state.latestRelease;
    if (rel == null || state.isMandatory) return;
    state = state.copyWith(dismissedVersionCode: rel.versionCode);
  }
}

AppRelease _sampleRelease({bool isMandatory = false}) => AppRelease(
      id: 'rel_280',
      versionName: '2.8.0',
      versionCode: 280,
      apkStoragePath: 'releases/miee-2.8.0.apk',
      releaseNotes: const [
        'More accurate synced lyrics: Cleaner timing and better matching.',
        'Smarter music discovery: Find tracks that fit your taste faster.',
        'Playback refinements: Smoother and more stable listening.',
      ],
      isActive: true,
      isMandatory: isMandatory,
      minimumSupportedVersion: isMandatory ? 280 : 1,
      apkSha256:
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      fileSize: 50960794, // ~48.6 MB
    );

Widget _pumpOverlay({
  required AppUpdateState updateState,
  required ThemeMode themeMode,
  bool isHomeReady = true,
}) {
  return ProviderScope(
    overrides: [
      appUpdateProvider.overrideWith((_) => _FakeUpdateNotifier(updateState)),
    ],
    child: MaterialApp(
      theme: AppTheme.theme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      home: Stack(
        children: [
          const Scaffold(body: Center(child: Text('Home'))),
          AppUpdateOverlayHost(isHomeReady: isHomeReady),
        ],
      ),
    ),
  );
}

void main() {
  group('Default Theme Migration & Persistence', () {
    test(
        'defaults to Light when no saved preference exists or value is invalid',
        () {
      expect(ThemeModeNotifier.parseThemeMode(null), ThemeMode.light);
      expect(ThemeModeNotifier.parseThemeMode(''), ThemeMode.light);
      expect(ThemeModeNotifier.parseThemeMode('unknown'), ThemeMode.light);
      expect(ThemeModeNotifier.readStoredThemeMode(), ThemeMode.light);
    });

    test('preserves explicit existing saved preferences', () {
      expect(ThemeModeNotifier.parseThemeMode('light'), ThemeMode.light);
      expect(ThemeModeNotifier.parseThemeMode('dark'), ThemeMode.dark);
      expect(ThemeModeNotifier.parseThemeMode('system'), ThemeMode.system);
    });
  });

  group('Redesigned Update Overlay — Light & Dark + States', () {
    testWidgets('renders optional update bottom sheet in Light and Dark themes',
        (tester) async {
      final state = AppUpdateState(
        status: UpdateStatus.available,
        availability: UpdateAvailability.optionalUpdate,
        latestRelease: _sampleRelease(),
      );

      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        await tester
            .pumpWidget(_pumpOverlay(updateState: state, themeMode: mode));
        await tester.pump();
        expect(find.text('Update available'), findsOneWidget);
        expect(find.text('Update now (48.6 MB)'), findsOneWidget);
        expect(find.text('Maybe later'), findsOneWidget);
        expect(find.text('More accurate synced lyrics'), findsOneWidget);
      }
    });

    testWidgets('optional update stays hidden before Home Screen is ready',
        (tester) async {
      final state = AppUpdateState(
        status: UpdateStatus.available,
        availability: UpdateAvailability.optionalUpdate,
        latestRelease: _sampleRelease(),
      );

      await tester.pumpWidget(
        _pumpOverlay(
          updateState: state,
          themeMode: ThemeMode.light,
          isHomeReady: false,
        ),
      );
      await tester.pump();
      expect(find.text('Update now (48.6 MB)'), findsNothing);
    });

    testWidgets(
        'mandatory update enforces display even off Home and hides Maybe later',
        (tester) async {
      final state = AppUpdateState(
        status: UpdateStatus.available,
        availability: UpdateAvailability.mandatoryUpdate,
        latestRelease: _sampleRelease(isMandatory: true),
      );

      await tester.pumpWidget(
        _pumpOverlay(
          updateState: state,
          themeMode: ThemeMode.light,
          isHomeReady: false,
        ),
      );
      await tester.pump();
      expect(find.text('Update required'), findsOneWidget);
      expect(find.text('Update now (48.6 MB)'), findsOneWidget);
      expect(find.text('Maybe later'), findsNothing);
    });

    testWidgets(
        'shows downloading progress and Cancel download without duplicate Update button',
        (tester) async {
      final state = AppUpdateState(
        status: UpdateStatus.downloading,
        availability: UpdateAvailability.optionalUpdate,
        latestRelease: _sampleRelease(),
        downloadProgress: 0.45,
        receivedBytes: 22 * 1024 * 1024,
        totalBytes: 48 * 1024 * 1024,
      );

      await tester.pumpWidget(
          _pumpOverlay(updateState: state, themeMode: ThemeMode.dark));
      await tester.pump();
      expect(find.text('Cancel download'), findsOneWidget);
      expect(find.textContaining('45%'), findsOneWidget);
      expect(find.textContaining('Update now'), findsNothing);
    });

    testWidgets('shows Install update when ready and Retry update on error',
        (tester) async {
      final ready = AppUpdateState(
        status: UpdateStatus.readyToInstall,
        availability: UpdateAvailability.optionalUpdate,
        latestRelease: _sampleRelease(),
      );
      await tester.pumpWidget(
          _pumpOverlay(updateState: ready, themeMode: ThemeMode.light));
      await tester.pump();
      expect(find.text('Install update'), findsOneWidget);

      final failed = AppUpdateState(
        status: UpdateStatus.error,
        availability: UpdateAvailability.optionalUpdate,
        latestRelease: _sampleRelease(),
        errorMessage: 'Download interrupted.',
      );
      await tester.pumpWidget(
        KeyedSubtree(
          key: const ValueKey('error_state'),
          child: _pumpOverlay(updateState: failed, themeMode: ThemeMode.dark),
        ),
      );
      await tester.pump();
      expect(find.text('Retry update'), findsOneWidget);
      expect(find.text('Download interrupted.'), findsOneWidget);
    });

    testWidgets('Maybe later dismisses optional update cleanly',
        (tester) async {
      final state = AppUpdateState(
        status: UpdateStatus.available,
        availability: UpdateAvailability.optionalUpdate,
        latestRelease: _sampleRelease(),
      );

      await tester.pumpWidget(
          _pumpOverlay(updateState: state, themeMode: ThemeMode.light));
      await tester.pump();
      await tester.tap(find.text('Maybe later'));
      await tester.pump();
      expect(find.text('Update now (48.6 MB)'), findsNothing);
    });
  });
}
