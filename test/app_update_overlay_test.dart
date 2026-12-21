import 'package:Miee/app/theme/app_colors.dart';
import 'package:Miee/features/updates/data/app_update_platform_bridge.dart';
import 'package:Miee/features/updates/data/app_update_repository.dart';
import 'package:Miee/features/updates/domain/app_release.dart';
import 'package:Miee/features/updates/presentation/widgets/app_update_card.dart';
import 'package:Miee/features/updates/providers/app_update_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBridge extends AppUpdatePlatformBridge {
  @override
  bool get isAndroidSupported => true;

  @override
  Future<AppVersionInfo> getAppVersion() async => const AppVersionInfo(
        versionName: '3.0.0',
        versionCode: 3,
        packageName: 'app.miee.music',
      );
}

class _FakeRepo extends AppUpdateRepository {
  @override
  Future<AppRelease?> fetchActiveRelease({bool useCache = true}) async => null;
}

class _TestUpdateNotifier extends AppUpdateNotifier {
  int downloadTriggers = 0;
  int ignoreTriggers = 0;

  _TestUpdateNotifier(AppUpdateState initial)
      : super(repository: _FakeRepo(), bridge: _FakeBridge()) {
    state = initial;
  }

  @override
  Future<void> downloadAndInstallUpdate() async {
    downloadTriggers++;
  }

  @override
  Future<void> ignoreCurrentUpdate() async {
    ignoreTriggers++;
    state = state.copyWith(dismissedVersionCode: state.latestRelease?.versionCode);
  }
}

AppRelease _sampleRelease({
  String versionName = '4.1.0',
  int versionCode = 5,
  bool isMandatory = false,
  int minimumSupportedVersion = 1,
  List<String> notes = const ['Improved playback', 'Better lyrics sync'],
  int fileSize = 30146560, // ~28.8 MB
}) {
  return AppRelease(
    id: 'rel-$versionCode',
    versionName: versionName,
    versionCode: versionCode,
    apkStoragePath: 'releases/miee-v$versionName-b$versionCode.apk',
    releaseNotes: notes,
    isActive: true,
    isMandatory: isMandatory,
    minimumSupportedVersion: minimumSupportedVersion,
    apkSha256: 'a' * 64,
    fileSize: fileSize,
  );
}

Widget _wrapOverlay(
  _TestUpdateNotifier notifier, {
  Brightness brightness = Brightness.light,
  Size size = const Size(412, 915),
}) {
  final tokens = brightness == Brightness.dark
      ? MieeSemanticColors.dark
      : MieeSemanticColors.light;
  return ProviderScope(
    overrides: [
      appUpdateProvider.overrideWith((_) => notifier),
    ],
    child: MaterialApp(
      theme: ThemeData(brightness: brightness, extensions: [tokens]),
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: const Scaffold(
          body: Stack(
            children: [
              Center(child: Text('Home Screen Content')),
              AppUpdateOverlayHost(),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('AppUpdateOverlayHost', () {
    testWidgets(
        'mandatory update renders centered overlay without close or Later',
        (tester) async {
      final notifier = _TestUpdateNotifier(
        AppUpdateState(
          status: UpdateStatus.available,
          availability: UpdateAvailability.mandatoryUpdate,
          installedVersion: const AppVersionInfo(
            versionName: '3.0.0',
            versionCode: 3,
            packageName: 'app.miee.music',
          ),
          latestRelease: _sampleRelease(isMandatory: true),
        ),
      );

      await tester.pumpWidget(_wrapOverlay(notifier));

      expect(find.text('Home Screen Content'), findsOneWidget);
      expect(find.text('Miee 4.1.0 is ready'), findsOneWidget);
      expect(find.textContaining('Required'), findsOneWidget);
      expect(find.text('Later'), findsNothing);
      expect(find.byTooltip('Close'), findsNothing);
      expect(find.text('Update'), findsOneWidget);

      // Tapping scrim outside the card must not dismiss mandatory update
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(notifier.ignoreTriggers, 0);
      expect(find.text('Miee 4.1.0 is ready'), findsOneWidget);
    });

    testWidgets('optional update shows Close and Later and dismisses cleanly',
        (tester) async {
      final notifier = _TestUpdateNotifier(
        AppUpdateState(
          status: UpdateStatus.available,
          availability: UpdateAvailability.optionalUpdate,
          installedVersion: const AppVersionInfo(
            versionName: '3.0.0',
            versionCode: 3,
            packageName: 'app.miee.music',
          ),
          latestRelease: _sampleRelease(isMandatory: false),
        ),
      );

      await tester
          .pumpWidget(_wrapOverlay(notifier, brightness: Brightness.dark));

      expect(find.textContaining('Optional'), findsOneWidget);
      expect(find.text('Later'), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);

      await tester.tap(find.text('Later'));
      await tester.pump();
      expect(notifier.ignoreTriggers, 1);
      expect(find.text('Miee 4.1.0 is ready'), findsNothing);
    });

    testWidgets('Update button invokes existing downloadAndInstallUpdate flow',
        (tester) async {
      final notifier = _TestUpdateNotifier(
        AppUpdateState(
          status: UpdateStatus.available,
          availability: UpdateAvailability.mandatoryUpdate,
          installedVersion: const AppVersionInfo(
            versionName: '3.0.0',
            versionCode: 3,
            packageName: 'app.miee.music',
          ),
          latestRelease: _sampleRelease(isMandatory: true),
        ),
      );

      await tester.pumpWidget(_wrapOverlay(notifier));
      await tester.tap(find.text('Update'));
      await tester.pump();

      expect(notifier.downloadTriggers, 1);
    });

    testWidgets(
        'long release notes scroll safely on small screens without overflow',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final longNotes = List<String>.generate(
        18,
        (i) =>
            'Release note item ${i + 1} with extra detail to test scrolling.',
      );
      final notifier = _TestUpdateNotifier(
        AppUpdateState(
          status: UpdateStatus.available,
          availability: UpdateAvailability.optionalUpdate,
          installedVersion: const AppVersionInfo(
            versionName: '3.0.0',
            versionCode: 3,
            packageName: 'app.miee.music',
          ),
          latestRelease: _sampleRelease(notes: longNotes),
        ),
      );

      await tester.pumpWidget(
        _wrapOverlay(
          notifier,
          brightness: Brightness.dark,
          size: const Size(320, 568),
        ),
      );

      expect(find.text('Update'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
