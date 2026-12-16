import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:Miee/app/theme/app_colors.dart';
import 'package:Miee/app/theme/app_theme.dart';
import 'package:Miee/app/theme/theme_provider.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:Miee/shared/widgets/app_search_bar.dart';
import 'package:Miee/shared/widgets/mini_player.dart';
import 'package:Miee/shared/widgets/song_tile.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    tempDir = await Directory.systemTemp.createTemp('miee_theme_test_');
    Hive.init(tempDir.path);
  });

  setUp(() async {
    if (Hive.isBoxOpen(HiveBoxes.preferences)) {
      await Hive.box<dynamic>(HiveBoxes.preferences).clear();
    } else {
      await Hive.openBox<dynamic>(HiveBoxes.preferences);
    }
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ThemeModeNotifier persistence', () {
    test('defaults to ThemeMode.system when no saved preference exists', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(themeModeProvider), ThemeMode.system);
    });

    test('persists and restores ThemeMode.light', () async {
      final container1 = ProviderContainer();
      await container1.read(themeModeProvider.notifier).setThemeMode(ThemeMode.light);
      expect(container1.read(themeModeProvider), ThemeMode.light);
      expect(
        Hive.box<dynamic>(HiveBoxes.preferences).get(PreferenceKeys.themeMode),
        'light',
      );
      container1.dispose();

      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      expect(container2.read(themeModeProvider), ThemeMode.light);
    });

    test('persists and restores ThemeMode.dark', () async {
      final container1 = ProviderContainer();
      await container1.read(themeModeProvider.notifier).setThemeMode(ThemeMode.dark);
      expect(container1.read(themeModeProvider), ThemeMode.dark);
      expect(
        Hive.box<dynamic>(HiveBoxes.preferences).get(PreferenceKeys.themeMode),
        'dark',
      );
      container1.dispose();

      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      expect(container2.read(themeModeProvider), ThemeMode.dark);
    });

    test('persists and restores ThemeMode.system', () async {
      final container1 = ProviderContainer();
      await container1.read(themeModeProvider.notifier).setThemeMode(ThemeMode.dark);
      await container1.read(themeModeProvider.notifier).setThemeMode(ThemeMode.system);
      expect(
        Hive.box<dynamic>(HiveBoxes.preferences).get(PreferenceKeys.themeMode),
        'system',
      );
      container1.dispose();

      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      expect(container2.read(themeModeProvider), ThemeMode.system);
    });

    test('falls back safely to ThemeMode.system on invalid stored values', () async {
      await Hive.box<dynamic>(HiveBoxes.preferences)
          .put(PreferenceKeys.themeMode, 'neon_purple');

      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(themeModeProvider), ThemeMode.system);

      await Hive.box<dynamic>(HiveBoxes.preferences)
          .put(PreferenceKeys.themeMode, 12345);
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      expect(container2.read(themeModeProvider), ThemeMode.system);
    });
  });

  group('Midnight Obsidian Dark Theme & Light Theme tokens', () {
    testWidgets('AppTheme.darkTheme uses Midnight Obsidian palette and #214ED6 cobalt', (tester) async {
      final dark = AppTheme.darkTheme;
      final tokens = dark.extension<MieeSemanticColors>()!;

      expect(dark.brightness, Brightness.dark);
      expect(dark.scaffoldBackgroundColor, const Color(0xFF0B0C0F));
      expect(tokens.backgroundPrimary, const Color(0xFF0B0C0F));
      expect(tokens.backgroundSecondary, const Color(0xFF121419));
      expect(tokens.surfaceCard, const Color(0xFF161920));
      expect(tokens.surfaceElevated, const Color(0xFF1E222B));
      expect(tokens.surfaceInput, const Color(0xFF1B1E26));
      expect(tokens.textPrimary, const Color(0xFFF4F5F7));
      expect(tokens.textSecondary, const Color(0xFF9CA3AF));
      expect(tokens.textMuted, const Color(0xFF6B7280));
      expect(tokens.borderSubtle, const Color(0xFF262A35));
      expect(tokens.accentCobalt, const Color(0xFF214ED6));
      expect(tokens.accentTint, const Color(0xFF4C74F0));
      expect(tokens.error, const Color(0xFFF87171));
    });

    testWidgets('AppTheme.theme preserves existing Light Mode tokens', (tester) async {
      final light = AppTheme.theme;
      final tokens = light.extension<MieeSemanticColors>()!;

      expect(light.brightness, Brightness.light);
      expect(light.scaffoldBackgroundColor, AppColors.background);
      expect(tokens.surfaceCard, AppColors.white);
      expect(tokens.textPrimary, AppColors.denseObsidian);
    });
  });

  group('Theme switching & shared widget brightness adaptation', () {
    testWidgets('switching themeMode updates active brightness without resetting state',
        (tester) async {
      final counterKey = GlobalKey<_StatefulCounterState>();

      await tester.pumpWidget(
        ProviderScope(
          child: Consumer(
            builder: (context, ref, _) {
              final mode = ref.watch(themeModeProvider);
              return MaterialApp(
                theme: AppTheme.theme,
                darkTheme: AppTheme.darkTheme,
                themeMode: mode,
                home: Scaffold(
                  body: _StatefulCounter(key: counterKey),
                ),
              );
            },
          ),
        ),
      );

      // Increment local widget state
      await tester.tap(find.text('Increment'));
      await tester.pump();
      expect(find.text('Count: 1'), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold)),
      );

      // Switch to Dark
      await container.read(themeModeProvider.notifier).setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(find.text('Count: 1'), findsOneWidget);
      final darkScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(
        Theme.of(tester.element(find.byType(Scaffold))).brightness,
        Brightness.dark,
      );
      expect(darkScaffold, isNotNull);

      // Switch to Light
      await container.read(themeModeProvider.notifier).setThemeMode(ThemeMode.light);
      await tester.pumpAndSettle();
      expect(find.text('Count: 1'), findsOneWidget);
      expect(
        Theme.of(tester.element(find.byType(Scaffold))).brightness,
        Brightness.light,
      );
    });

    testWidgets('shared widgets render cleanly in both Light and Dark themes',
        (tester) async {
      const sampleTrack = Track(
        id: 't1',
        title: 'Midnight Melody',
        artist: 'Anirudh Ravichander',
        duration: '3:30',
        imageUrl: '',
        filePath: '',
      );

      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.theme,
              darkTheme: AppTheme.darkTheme,
              themeMode: mode,
              home: Scaffold(
                body: Column(
                  children: [
                    const AppSearchBar(),
                    SongTile(
                      title: sampleTrack.title,
                      artist: sampleTrack.artist,
                      duration: '3:30',
                    ),
                    MiniPlayer(
                      musicItem: sampleTrack,
                      isPlaying: true,
                      progress: 0.4,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Midnight Melody'), findsNWidgets(2));
        expect(find.text('Anirudh Ravichander'), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      }
    });
  });
}

class _StatefulCounter extends StatefulWidget {
  const _StatefulCounter({super.key});

  @override
  State<_StatefulCounter> createState() => _StatefulCounterState();
}

class _StatefulCounterState extends State<_StatefulCounter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('Count: $_count', style: TextStyle(color: context.colors.textPrimary)),
        ElevatedButton(
          onPressed: () => setState(() => _count++),
          child: const Text('Increment'),
        ),
      ],
    );
  }
}
