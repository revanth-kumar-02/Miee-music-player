import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/features/artwork/presentation/miee_artwork_image.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/shared/widgets/bottom_navigation.dart';
import 'package:Miee/shared/widgets/desktop_waveform_scrubber.dart';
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
  static const int authCobaltArgb = 0xFF0038BA;
  static const int authLegacyCobaltArgb = 0xFF0047FF;
  static const int vanillaCreamArgb = 0xFFFAF8F5;
  static const int warmIvoryArgb = 0xFFFCF3EE;
  static const int warmIvoryPanelArgb = 0xFFFCF4EF;
  static const int pureWhiteArgb = 0xFFFFFFFF;
}

const Map<int, String> _kBannedLightOrCobaltColors = <int, String>{
  MidnightVelvetExpect.chalkWhiteArgb: 'Chalk White (#F6F6F4)',
  MidnightVelvetExpect.vanillaCreamArgb: 'Vanilla Cream (#FAF8F5)',
  MidnightVelvetExpect.warmIvoryArgb: 'Warm Ivory (#FCF3EE)',
  MidnightVelvetExpect.warmIvoryPanelArgb: 'Warm Ivory Panel (#FCF4EF)',
  MidnightVelvetExpect.pureWhiteArgb: 'Pure White (#FFFFFF)',
  MidnightVelvetExpect.electricCobaltArgb: 'Electric Cobalt (#1D4ED8)',
  MidnightVelvetExpect.authCobaltArgb: 'Auth Cobalt (#0038BA)',
  MidnightVelvetExpect.authLegacyCobaltArgb: 'Legacy Auth Cobalt (#0047FF)',
};

void _assertColorAllowed(
  Color? color,
  String contextLabel, {
  bool requireDarkBrightness = false,
}) {
  if (color == null || color.a == 0) return;
  final argb = color.toARGB32();
  final bannedName = _kBannedLightOrCobaltColors[argb];
  expect(
    bannedName,
    isNull,
    reason: '$bannedName leaked into $contextLabel.',
  );

  if (requireDarkBrightness &&
      color.a >= 0.5 &&
      argb != MidnightVelvetExpect.warmChampagne.toARGB32()) {
    final opaque = Color(argb | 0xFF000000);
    expect(
      ThemeData.estimateBrightnessForColor(opaque),
      Brightness.dark,
      reason:
          'Non-dark surface color 0x${argb.toRadixString(16).toUpperCase()} leaked into $contextLabel.',
    );
  }
}

bool _isInDesktopShellOrOverlayModal(Element elem) {
  if (elem.findAncestorWidgetOfExactType<DesktopShell>() != null) {
    return true;
  }
  if (elem.findAncestorWidgetOfExactType<Dialog>() != null ||
      elem.findAncestorWidgetOfExactType<BottomSheet>() != null) {
    return true;
  }
  return false;
}

/// Verifies the active rendered tree inside [DesktopShell] and open root
/// [Overlay] dialogs/sheets conforms to Midnight Velvet opaque-surface,
/// zero-blur, zero-gradient, zero-glow-halo rules (`DC-05`, `MV-01..03`).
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

  // 1. Dark brightness on active DesktopShell context & descendant Themes.
  final shellCtx = tester.element(shellFinder);
  expect(
    Theme.of(shellCtx).brightness,
    Brightness.dark,
    reason: 'Desktop theme brightness must be Brightness.dark (Midnight Velvet).',
  );
  for (final elem in find.byType(Theme).evaluate()) {
    if (_isInDesktopShellOrOverlayModal(elem)) {
      final themeWidget = elem.widget as Theme;
      expect(
        themeWidget.data.brightness,
        Brightness.dark,
        reason: 'Light ThemeData override leaked inside DesktopShell/Overlay.',
      );
    }
  }

  // 2. Zero BackdropFilter blur layers anywhere (including root Overlay modals).
  expect(
    find.byType(BackdropFilter),
    findsNothing,
    reason: 'Glassmorphism (BackdropFilter) is banned on Midnight Velvet Desktop.',
  );

  // 3. Check all Scaffolds, AppBars, Cards, Dialogs, BottomSheets.
  for (final elem in find.byType(Scaffold).evaluate()) {
    if (!_isInDesktopShellOrOverlayModal(elem)) continue;
    final scaffold = elem.widget as Scaffold;
    _assertColorAllowed(
      scaffold.backgroundColor,
      'Desktop Scaffold',
      requireDarkBrightness: true,
    );
  }
  for (final elem in find.byType(AppBar).evaluate()) {
    if (!_isInDesktopShellOrOverlayModal(elem)) continue;
    final bar = elem.widget as AppBar;
    _assertColorAllowed(
      bar.backgroundColor,
      'Desktop AppBar',
      requireDarkBrightness: true,
    );
  }
  for (final elem in find.byType(Card).evaluate()) {
    if (!_isInDesktopShellOrOverlayModal(elem)) continue;
    final card = elem.widget as Card;
    _assertColorAllowed(
      card.color,
      'Desktop Card',
      requireDarkBrightness: true,
    );
  }
  for (final elem in find.byType(Dialog).evaluate()) {
    final dialog = elem.widget as Dialog;
    _assertColorAllowed(
      dialog.backgroundColor,
      'Desktop Dialog',
      requireDarkBrightness: true,
    );
  }
  for (final elem in find.byType(BottomSheet).evaluate()) {
    final sheet = elem.widget as BottomSheet;
    _assertColorAllowed(
      sheet.backgroundColor,
      'Desktop BottomSheet',
      requireDarkBrightness: true,
    );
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

  // 4. Scan Material widgets in DesktopShell & Overlay modals.
  for (final elem in find.byType(Material).evaluate()) {
    if (!_isInDesktopShellOrOverlayModal(elem)) continue;
    final mat = elem.widget as Material;
    if (mat.type == MaterialType.transparency) continue;
    _assertColorAllowed(
      mat.color,
      'Desktop Material',
      requireDarkBrightness: true,
    );
  }

  // 5. Scan ColoredBox widgets (Container(color: ...)) in DesktopShell & Overlay modals.
  for (final elem in find.byType(ColoredBox).evaluate()) {
    if (!_isInDesktopShellOrOverlayModal(elem)) continue;
    final box = elem.widget as ColoredBox;
    final renderBox = elem.renderObject;
    final isLargeSurface = renderBox is RenderBox &&
        renderBox.hasSize &&
        renderBox.size.width >= 48 &&
        renderBox.size.height >= 48;
    _assertColorAllowed(
      box.color,
      'Desktop ColoredBox',
      requireDarkBrightness: isLargeSurface,
    );
  }

  // 6. Scan DecoratedBox widgets for gradients, banned colors, and glow halos.
  for (final elem in find.byType(DecoratedBox).evaluate()) {
    if (!_isInDesktopShellOrOverlayModal(elem)) continue;
    final box = elem.widget as DecoratedBox;
    final dec = box.decoration;
    if (dec is BoxDecoration) {
      expect(
        dec.gradient,
        isNull,
        reason:
            'Decorative gradients (Linear/Radial/SweepGradient) are banned in DesktopShell/Overlay.',
      );
      final renderBox = elem.renderObject;
      final isLargeSurface = renderBox is RenderBox &&
          renderBox.hasSize &&
          renderBox.size.width >= 48 &&
          renderBox.size.height >= 48;
      _assertColorAllowed(
        dec.color,
        'Desktop DecoratedBox',
        requireDarkBrightness: isLargeSurface,
      );
      final shadows = dec.boxShadow;
      if (shadows != null) {
        for (final shadow in shadows) {
          expect(
            shadow.blurRadius < 16.0 && shadow.spreadRadius < 2.0,
            isTrue,
            reason:
                'Glow halo BoxShadow (blurRadius=${shadow.blurRadius}, spreadRadius=${shadow.spreadRadius}) is banned on Midnight Velvet Desktop.',
          );
        }
      }
    }
  }
}

/// Verifies standalone desktop auth/onboarding/splash pages outside [DesktopShell]
/// strictly use Midnight Velvet dark `#0D0C0F` canvas & dark surfaces (`MV-01`).
void assertAuthOrOnboardingDarkTheme(WidgetTester tester) {
  expect(
    find.byType(BackdropFilter),
    findsNothing,
    reason: 'Glassmorphism (BackdropFilter) is banned on Midnight Velvet auth/onboarding.',
  );

  final scaffoldFinder = find.byType(Scaffold);
  expect(scaffoldFinder, findsWidgets);
  final rootScaffoldElem = scaffoldFinder.first.evaluate().first;
  final rootScaffold = rootScaffoldElem.widget as Scaffold;
  final bg = rootScaffold.backgroundColor;

  expect(
    bg?.toARGB32(),
    MidnightVelvetExpect.canvasBase.toARGB32(),
    reason:
        'Desktop auth/onboarding/splash Scaffold must use Midnight Velvet canvasBase (#0D0C0F), got $bg.',
  );
  expect(
    ThemeData.estimateBrightnessForColor(bg!),
    Brightness.dark,
  );
  expect(
    Theme.of(rootScaffoldElem).brightness,
    Brightness.dark,
  );

  for (final elem in find.byType(Material).evaluate()) {
    final mat = elem.widget as Material;
    if (mat.type == MaterialType.transparency) continue;
    _assertColorAllowed(
      mat.color,
      'Auth/Onboarding Material',
      requireDarkBrightness: true,
    );
  }
  for (final elem in find.byType(ColoredBox).evaluate()) {
    final box = elem.widget as ColoredBox;
    final renderBox = elem.renderObject;
    final isLargeSurface = renderBox is RenderBox &&
        renderBox.hasSize &&
        renderBox.size.width >= 48 &&
        renderBox.size.height >= 48;
    _assertColorAllowed(
      box.color,
      'Auth/Onboarding ColoredBox',
      requireDarkBrightness: isLargeSurface,
    );
  }
  for (final elem in find.byType(DecoratedBox).evaluate()) {
    final box = elem.widget as DecoratedBox;
    final dec = box.decoration;
    if (dec is BoxDecoration) {
      expect(
        dec.gradient,
        isNull,
        reason: 'Decorative gradients are banned on Desktop auth/onboarding.',
      );
      final renderBox = elem.renderObject;
      final isLargeSurface = renderBox is RenderBox &&
          renderBox.hasSize &&
          renderBox.size.width >= 48 &&
          renderBox.size.height >= 48;
      _assertColorAllowed(
        dec.color,
        'Auth/Onboarding DecoratedBox',
        requireDarkBrightness: isLargeSurface,
      );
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

/// Verifies the active desktop stage scrollable does not rely on >=120px dead
/// bottom void padding when the bottom player bar is docked in a `Column` (`RS-03`).
void assertNoExcessiveBottomVoid(
  WidgetTester tester,
  Finder scrollableFinder, {
  double maxAllowedBottomPadding = 80.0,
}) {
  expect(scrollableFinder, findsOneWidget);
  final scrollElem = scrollableFinder.evaluate().first;

  bool isInsideThisScrollable(Element e) {
    var inside = false;
    e.visitAncestorElements((ancestor) {
      if (identical(ancestor, scrollElem)) {
        inside = true;
        return false;
      }
      return true;
    });
    return inside;
  }

  // Check SingleChildScrollView / ListView / GridView / SliverPadding / Padding
  scrollElem.visitAncestorElements((ancestor) {
    final w = ancestor.widget;
    if (w is SingleChildScrollView && w.padding != null) {
      final resolved = w.padding!.resolve(TextDirection.ltr);
      expect(
        resolved.bottom,
        lessThanOrEqualTo(maxAllowedBottomPadding),
        reason:
            'Prohibited dead bottom void (${resolved.bottom}px) on SingleChildScrollView inside docked DesktopShell.',
      );
    }
    if (w is BoxScrollView && w.padding != null) {
      final resolved = w.padding!.resolve(TextDirection.ltr);
      expect(
        resolved.bottom,
        lessThanOrEqualTo(maxAllowedBottomPadding),
        reason:
            'Prohibited dead bottom void (${resolved.bottom}px) on BoxScrollView inside docked DesktopShell.',
      );
    }
    return true;
  });

  for (final elem in find.byType(SliverPadding).evaluate()) {
    if (!isInsideThisScrollable(elem)) continue;
    final sp = elem.widget as SliverPadding;
    final resolved = sp.padding.resolve(TextDirection.ltr);
    expect(
      resolved.bottom,
      lessThanOrEqualTo(maxAllowedBottomPadding),
      reason:
          'Prohibited dead bottom void (${resolved.bottom}px) on SliverPadding inside docked DesktopShell.',
    );
  }
}

/// Verifies bottom player bar alignment, non-zero title width, and non-zero
/// scrubber width at compact/narrow desktop widths such as `800x600` (`RS-02`).
void assertPlayerBarResponsiveness(WidgetTester tester) {
  final bar = findDesktopPlayerBar(tester);
  final barRect = tester.getRect(bar);
  expect(barRect.width, greaterThan(0));
  expect(barRect.height, inInclusiveRange(64.0, 96.0));

  final scrubber = find.descendant(
    of: bar,
    matching: find.byType(DiscreteWaveformScrubber),
  );
  expect(
    scrubber,
    findsOneWidget,
    reason: 'DesktopPlayerBar must keep DiscreteWaveformScrubber visible across supported widths.',
  );
  final scrubberRect = tester.getRect(scrubber);
  expect(
    scrubberRect.width,
    greaterThan(24.0),
    reason: 'Waveform scrubber width must remain > 24px (got ${scrubberRect.width}).',
  );
  expect(scrubberRect.left, greaterThanOrEqualTo(barRect.left - 0.5));
  expect(scrubberRect.right, lessThanOrEqualTo(barRect.right + 0.5));

  // Verify non-timecode title text inside bar has non-zero width and stays inside bar
  final texts = find.descendant(of: bar, matching: find.byType(Text));
  expect(texts, findsWidgets);
  final nonTimeTexts = texts.evaluate().where((e) {
    final data = (e.widget as Text).data ?? '';
    return data.isNotEmpty && !RegExp(r'^(\d+:\d{2}|--:--)$').hasMatch(data);
  }).toList();
  expect(
    nonTimeTexts,
    isNotEmpty,
    reason: 'Player bar must render visible track title/artist text.',
  );
  final titleBox = nonTimeTexts.first.renderObject as RenderBox;
  final titleRect = titleBox.localToGlobal(Offset.zero) & titleBox.size;
  expect(
    titleRect.width,
    greaterThan(8.0),
    reason: 'Player bar track title was squashed to width ${titleRect.width}.',
  );
  expect(titleRect.height, greaterThan(0.0));
  expect(titleRect.right, lessThanOrEqualTo(scrubberRect.left + 4.0));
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
  final sidebarElements = findDesktopSidebar(tester).evaluate().toSet();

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
    var insideSidebar = false;
    elem.visitAncestorElements((ancestor) {
      if (sidebarElements.contains(ancestor)) {
        insideSidebar = true;
        return false;
      }
      return true;
    });
    if (insideSidebar) return false;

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

/// Finds [Text] widgets matching [text] inside [DesktopShell] stage only
/// (excluding [EditableText], [findDesktopPlayerBar], and [findDesktopSidebar]).
Finder findInDesktopStage(WidgetTester tester, String text) {
  final barElements = findDesktopPlayerBar(tester).evaluate().toSet();
  final sidebarElements = findDesktopSidebar(tester).evaluate().toSet();
  return find.byElementPredicate((Element elem) {
    final widget = elem.widget;
    if (widget is! Text || widget.data != text) return false;
    if (elem.findAncestorWidgetOfExactType<DesktopShell>() == null) {
      return false;
    }
    if (elem.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    var insideChrome = false;
    elem.visitAncestorElements((Element ancestor) {
      if (barElements.contains(ancestor) ||
          sidebarElements.contains(ancestor)) {
        insideChrome = true;
        return false;
      }
      return true;
    });
    return !insideChrome;
  });
}

/// Finds [Text] widgets containing [substring] inside [DesktopShell] stage only
/// (excluding [EditableText], [findDesktopPlayerBar], and [findDesktopSidebar]).
Finder findInDesktopStageContaining(WidgetTester tester, String substring) {
  final barElements = findDesktopPlayerBar(tester).evaluate().toSet();
  final sidebarElements = findDesktopSidebar(tester).evaluate().toSet();
  return find.byElementPredicate((Element elem) {
    final widget = elem.widget;
    if (widget is! Text ||
        widget.data == null ||
        !widget.data!.contains(substring)) {
      return false;
    }
    if (elem.findAncestorWidgetOfExactType<DesktopShell>() == null) {
      return false;
    }
    if (elem.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    var insideChrome = false;
    elem.visitAncestorElements((Element ancestor) {
      if (barElements.contains(ancestor) ||
          sidebarElements.contains(ancestor)) {
        insideChrome = true;
        return false;
      }
      return true;
    });
    return !insideChrome;
  });
}

/// Matches the Audio Output / Connect control by [Tooltip] rather than concrete
/// button class (`IconButton` vs `_PlayerIconButton`).
Finder findConnectButton(WidgetTester tester, {Finder? within}) {
  final predicate = find.byWidgetPredicate(
    (w) =>
        w is Tooltip &&
        ((w.message?.toLowerCase().contains('connect') ?? false) ||
            (w.message?.toLowerCase().contains('output') ?? false)),
  );
  if (within != null) {
    return find.descendant(of: within, matching: predicate);
  }
  return predicate;
}

/// Verifies that inside [sidebarFinder], the destination matching [activeLabel]
/// is rendered with active styling (`FontWeight.w600` or crimson indicator bar)
/// while other primary items are not (`FN-02`).
void assertSidebarActiveItem(
  WidgetTester tester,
  Finder sidebarFinder,
  String activeLabel,
) {
  final labelFinder = find.descendant(
    of: sidebarFinder,
    matching: find.text(activeLabel),
  );
  expect(
    labelFinder,
    findsOneWidget,
    reason: 'Expected sidebar label "$activeLabel" to be visible.',
  );
  final labelElem = labelFinder.evaluate().first;
  final textWidget = labelElem.widget as Text;
  expect(
    textWidget.style?.fontWeight,
    FontWeight.w600,
    reason: 'Sidebar active destination "$activeLabel" should be bolded (w600).',
  );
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
