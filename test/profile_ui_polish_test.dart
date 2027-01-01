import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:Miee/app/theme/app_theme.dart';
import 'package:Miee/features/about/presentation/miee_dedication_page.dart';

void main() {
  group('Profile UI Polish — About Miee Dedication Theme Contrast', () {
    testWidgets('Dark theme renders readable muted-rose heading and quote text',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: const MieeDedicationPage(),
        ),
      );
      await tester.pumpAndSettle();

      final headingFinder = find.text('Some names are more than names.');
      expect(headingFinder, findsOneWidget);
      final headingWidget = tester.widget<Text>(headingFinder);
      expect(
        headingWidget.style?.color?.computeLuminance(),
        greaterThan(0.55),
      );

      final quoteFinder = find.text(
        "A name, a memory, and a feeling I'll always keep close that made to live on in music.",
      );
      expect(quoteFinder, findsOneWidget);
      final quoteWidget = tester.widget<Text>(quoteFinder);
      expect(
        quoteWidget.style?.color?.computeLuminance(),
        greaterThan(0.45),
      );
      expect(
        find.text("Some stories don't need to be told to be remembered."),
        findsOneWidget,
      );
    });

    testWidgets(
        'Light theme preserves dark charcoal editorial heading and quote',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.light,
          home: const MieeDedicationPage(),
        ),
      );
      await tester.pumpAndSettle();

      final headingWidget = tester.widget<Text>(
        find.text('Some names are more than names.'),
      );
      expect(
        headingWidget.style?.color?.computeLuminance(),
        lessThan(0.15),
      );

      final quoteWidget = tester.widget<Text>(
        find.text(
          "A name, a memory, and a feeling I'll always keep close that made to live on in music.",
        ),
      );
      expect(
        quoteWidget.style?.color?.computeLuminance(),
        lessThan(0.15),
      );
    });

    testWidgets('Back navigation from /about-miee returns to previous route',
        (tester) async {
      final router = GoRouter(
        initialLocation: '/profile',
        routes: [
          GoRoute(
            path: '/profile',
            builder: (context, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => context.push('/about-miee'),
                  child: const Text('About Miee'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/about-miee',
            builder: (_, __) => const MieeDedicationPage(),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.theme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('About Miee'));
      await tester.pumpAndSettle();
      expect(find.text('Some names are more than names.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('About Miee'), findsOneWidget);
      expect(find.text('Some names are more than names.'), findsNothing);
    });
  });
}
