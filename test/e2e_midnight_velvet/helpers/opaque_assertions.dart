import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/features/artwork/presentation/miee_artwork_image.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/shared/widgets/bottom_navigation.dart';
import 'package:Miee/shared/widgets/main_app_shell.dart';

/// Canonical Midnight Velvet opaque palette values (`design_spec.md §1.2`).
abstract class MidnightVelvetExpect {
  static const Color canvasBase = Color(0xFF0D0C0F);
  static const Color surfaceSidebar = Color(0xFF121115);
  static const Color surfacePrimary = Color(0xFF16141A);
  static const Color surfaceElevated = Color(0xFF1E1B23);
  static const Color surfaceRecessed = Color(0xFF0A090C);
  static const Color velvetCrimson = Color(0xFFC93B56);
  static const Color warmChampagne = Color(0xFFD8A86E);
  static const Color errorContainer = Color(0xFF2B1618);
  static const Color artworkFallbackBg = Color(0xFF1B1821);

  // Banned light-mode / legacy colors that must never leak onto Desktop.
  static const int chalkWhiteArgb = 0xFFF6F6F4;
  static const int electricCobaltArgb = 0xFF1D4ED8;
  static const int vanillaCreamArgb = 0xFFFAF8F5;
}

/// Verifies the active rendered tree inside [DesktopShell] conforms to
/// Midnight Velvet opaque-surface, zero-blur, zero-gradient rules (`DC-05`, `MV-01..03`).
void assertMidnightVelvetTheme(
  WidgetTester tester, {
  bool checkCanvasHex = true,
}) {
  final shellFinder = find.byType(DesktopShell);
  expect(
    shellFinder,
    findsOneWidget,
    reason: 'Desktop views must render inside a single DesktopShell.',
  );

  // 1. Dark brightness on active DesktopShell context.
  final shellCtx = tester.element(shellFinder);
  expect(
    Theme.of(shellCtx).brightness,
    Brightness.dark,
    reason: 'Desktop theme brightness must be Brightness.dark (Midnight Velvet).',
  );

  // 2. Zero BackdropFilter blur layers inside DesktopShell.
  final blurFinder = find.descendant(
    of: shellFinder,
    matching: find.byType(BackdropFilter),
  );
  expect(
    blurFinder,
    findsNothing,
    reason: 'Glassmorphism (BackdropFilter) is banned on Midnight Velvet Desktop.',
  );

  // 3. Check Scaffolds inside DesktopShell.
  final scaffolds = tester.widgetList<Scaffold>(
    find.descendant(of: shellFinder, matching: find.byType(Scaffold)),
  );
  for (final scaffold in scaffolds) {
    final bg = scaffold.backgroundColor;
    if (bg != null) {
      final argb = bg.toARGB32();
      expect(
        argb,
        isNot(MidnightVelvetExpect.chalkWhiteArgb),
        reason: 'Chalk White (#F6F6F4) leaked into a Desktop Scaffold.',
      );
      expect(
        argb,
        isNot(MidnightVelvetExpect.vanillaCreamArgb),
        reason: 'Vanilla Cream (#FAF8F5) leaked into a Desktop Scaffold.',
      );
      expect(
        argb,
        isNot(Colors.white.toARGB32()),
        reason: 'Pure white leaked into a Desktop Scaffold.',
      );
    }
  }

  if (checkCanvasHex) {
    final rootScaffold = tester.widget<Scaffold>(
      find.descendant(of: shellFinder, matching: find.byType(Scaffold)).first,
    );
    expect(
      rootScaffold.backgroundColor?.toARGB32(),
      MidnightVelvetExpect.canvasBase.toARGB32(),
      reason: 'Root DesktopShell Scaffold must use #0D0C0F canvasBase.',
    );
  }

  // 4. Scan DecoratedBox widgets for banned gradients or Chalk/Cobalt leaks.
  final decoratedBoxes = tester.widgetList<DecoratedBox>(
    find.descendant(of: shellFinder, matching: find.byType(DecoratedBox)),
  );
  for (final box in decoratedBoxes) {
    final dec = box.decoration;
    if (dec is BoxDecoration) {
      expect(
        dec.gradient,
        isNull,
        reason: 'Decorative gradients (Linear/Radial/SweepGradient) are banned in DesktopShell.',
      );
      final colorArgb = dec.color?.toARGB32();
      if (colorArgb != null) {
        expect(
          colorArgb,
          isNot(MidnightVelvetExpect.chalkWhiteArgb),
          reason: 'Chalk White (#F6F6F4) container leaked into DesktopShell.',
        );
        expect(
          colorArgb,
          isNot(MidnightVelvetExpect.electricCobaltArgb),
          reason: 'Electric Cobalt (#1D4ED8) container leaked into DesktopShell.',
        );
      }
    }
  }
}

/// Verifies Android isolation: [MainAppShell] + light Nordic Cobalt [AppTheme]
/// and zero [DesktopShell] or Windows-only copy (`AN-01`, `AN-02`).
void assertNordicCobaltAndroidTheme(
  WidgetTester tester, {
  bool expectBottomNav = true,
}) {
  expect(
    find.byType(DesktopShell),
    findsNothing,
    reason: 'Android must NEVER mount DesktopShell (even on tablets >= 960px).',
  );
  expect(
    find.byType(MainAppShell),
    findsOneWidget,
    reason: 'Android must stay on MainAppShell.',
  );
  final shellSize = tester.getSize(find.byType(MainAppShell));
  if (shellSize.width < 960 && expectBottomNav) {
    expect(
      find.byType(BottomNavigation),
      findsOneWidget,
      reason: 'Android phone MainAppShell must render BottomNavigation.',
    );
  } else {
    // On >=960px tablet viewports or pushed detail routes, MainAppShell omits
    // BottomNavigation (`qa_checklist.md AN-01`, `main_app_shell.dart`).
    expect(
      find.byType(MainAppShell),
      findsOneWidget,
    );
  }

  final shellCtx = tester.element(find.byType(MainAppShell));
  expect(
    Theme.of(shellCtx).brightness,
    Brightness.light,
    reason: 'Android default theme brightness must remain light Nordic Cobalt.',
  );
  expect(
    find.textContaining('Indexed Windows Audio Folders'),
    findsNothing,
    reason: 'Windows-only copy must never appear on Android.',
  );
}

/// Verifies that after scrolling [scrollableFinder] to its maximum scroll extent,
/// [lastItemFinder] sits completely above [bottomBarFinder] (`RS-03`).
Future<void> assertZeroBottomBarOverlap(
  WidgetTester tester, {
  required Finder scrollableFinder,
  required Finder bottomBarFinder,
  required Finder lastItemFinder,
}) async {
  expect(scrollableFinder, findsOneWidget);
  expect(bottomBarFinder, findsOneWidget);

  final scrollableState = tester.state<ScrollableState>(scrollableFinder);
  final position = scrollableState.position;
  for (var i = 0; i < 4; i++) {
    if (position.maxScrollExtent > position.pixels) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    } else {
      break;
    }
  }

  expect(
    lastItemFinder,
    findsWidgets,
    reason: 'Expected bottom-most item ($lastItemFinder) to be rendered at scroll end.',
  );
  final lastRect = tester.getRect(lastItemFinder.last);
  final barRect = tester.getRect(bottomBarFinder);

  expect(
    lastRect.bottom,
    lessThanOrEqualTo(barRect.top + 0.5),
    reason: 'Bottom item (${lastRect.bottom}) overlaps bottom bar (${barRect.top}).',
  );
}

/// Finds the persistent desktop bottom player bar container inside [DesktopShell]
/// dynamically across rebuilds without coupling to `DesktopFloatingPlayer` vs
/// `DesktopPlayerBar` class names.
Finder findDesktopPlayerBar(WidgetTester tester) {
  final shellFinder = find.byType(DesktopShell);
  expect(shellFinder, findsOneWidget);
  final shellBox = tester.renderObject<RenderBox>(shellFinder);
  final shellRect =
      shellBox.localToGlobal(Offset.zero) & shellBox.size;

  final candidate = find.byElementPredicate((Element elem) {
    if (elem.widget is! Container) return false;
    if (elem.findAncestorWidgetOfExactType<DesktopShell>() == null) {
      return false;
    }
    final box = elem.renderObject;
    if (box is! RenderBox || !box.hasSize) return false;
    final top = box.localToGlobal(Offset.zero).dy;
    return box.size.width >= shellRect.width - 2.0 &&
        box.size.height >= 64.0 &&
        box.size.height <= 96.0 &&
        top >= shellRect.bottom - 104.0;
  });
  expect(candidate, findsWidgets);
  return candidate.first;
}

/// Finds the left navigation rail container inside [DesktopShell] dynamically
/// across rebuilds without coupling to `DesktopSidebar` internal constructor changes.
Finder findDesktopSidebar(WidgetTester tester) {
  final shellFinder = find.byType(DesktopShell);
  expect(shellFinder, findsOneWidget);
  final shellBox = tester.renderObject<RenderBox>(shellFinder);
  final shellRect =
      shellBox.localToGlobal(Offset.zero) & shellBox.size;

  final candidate = find.byElementPredicate((Element elem) {
    if (elem.widget is! Container) return false;
    if (elem.findAncestorWidgetOfExactType<DesktopShell>() == null) {
      return false;
    }
    final box = elem.renderObject;
    if (box is! RenderBox || !box.hasSize) return false;
    final left = box.localToGlobal(Offset.zero).dx;
    return box.size.width >= 56.0 &&
        box.size.width <= 260.0 &&
        box.size.height >= shellRect.height - 110.0 &&
        left <= shellRect.left + 2.0;
  });
  expect(candidate, findsWidgets);
  return candidate.first;
}

/// Finds the primary stage [Scrollable] inside [DesktopShell] (excluding the
/// sidebar rail's internal [ListView]).
Finder findDesktopStageScrollable(WidgetTester tester) {
  final shellFinder = find.byType(DesktopShell);
  expect(shellFinder, findsOneWidget);
  final candidate = find.byElementPredicate((Element elem) {
    if (elem.widget is! Scrollable) return false;
    final scrollable = elem.widget as Scrollable;
    if (scrollable.axisDirection != AxisDirection.down &&
        scrollable.axisDirection != AxisDirection.up) {
      return false;
    }
    if (elem.findAncestorWidgetOfExactType<DesktopShell>() == null) {
      return false;
    }
    final box = elem.renderObject;
    if (box is! RenderBox || !box.hasSize) return false;
    return box.size.width > 260.0;
  });
  expect(candidate, findsWidgets);
  final matches = candidate.evaluate().toList();
  if (matches.length == 1) {
    return candidate.first;
  }
  Element best = matches.first;
  double bestExtent = -1;
  for (final elem in matches) {
    if (elem is StatefulElement && elem.state is ScrollableState) {
      final pos = (elem.state as ScrollableState).position;
      if (pos.hasContentDimensions && pos.maxScrollExtent > bestExtent) {
        bestExtent = pos.maxScrollExtent;
        best = elem;
      }
    }
  }
  return find.byElementPredicate((Element e) => identical(e, best));
}

/// Finds [Text] widgets matching [text] inside [DesktopShell] excluding any
/// [EditableText] inputs and excluding [findDesktopPlayerBar].
Finder findInDesktopStage(WidgetTester tester, String text) {
  final barElements = findDesktopPlayerBar(tester).evaluate().toSet();
  return find.byElementPredicate((Element elem) {
    final widget = elem.widget;
    if (widget is! Text || widget.data != text) return false;
    if (elem.findAncestorWidgetOfExactType<DesktopShell>() == null) {
      return false;
    }
    if (elem.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    var insideBar = false;
    elem.visitAncestorElements((Element ancestor) {
      if (barElements.contains(ancestor)) {
        insideBar = true;
        return false;
      }
      return true;
    });
    return !insideBar;
  });
}

/// Asserts that a rendered modal/dialog/sheet fits cleanly inside [viewport] (`RS-05`).
void assertModalFitsViewport(
  WidgetTester tester,
  Finder modalFinder,
  Size viewport,
) {
  expect(modalFinder, findsOneWidget);
  final rect = tester.getRect(modalFinder);
  expect(rect.left, greaterThanOrEqualTo(-0.5));
  expect(rect.top, greaterThanOrEqualTo(-0.5));
  expect(rect.right, lessThanOrEqualTo(viewport.width + 0.5));
  expect(rect.bottom, lessThanOrEqualTo(viewport.height + 0.5));
}

/// Asserts rendered [MieeArtworkImage] card frames inside [scope] preserve 1:1
/// aspect ratio (`1.0 +/- 0.03`) (`MV-03`, `design_spec.md §1.5`).
void assertOneToOneArtworkFrames(WidgetTester tester, Finder scope) {
  final images = find.descendant(
    of: scope,
    matching: find.byType(MieeArtworkImage),
  );
  for (final element in images.evaluate()) {
    final renderBox = element.renderObject;
    if (renderBox is RenderBox && renderBox.hasSize) {
      final size = renderBox.size;
      if (size.width >= 32 && size.height >= 32) {
        final ratio = size.width / size.height;
        expect(
          ratio,
          closeTo(1.0, 0.03),
          reason: 'MieeArtworkImage rendered non-square aspect ratio $ratio ($size).',
        );
      }
    }
  }
}
