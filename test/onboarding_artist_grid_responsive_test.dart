import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/onboarding/presentation/artist_selection_page.dart';
import 'package:Miee/features/onboarding/providers/onboarding_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// 2x2 valid RGBA PNG bytes for network image decoding tests without hitting the network.
final List<int> _kTestPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR42mP8z8BQz0AEwMjAwAAAuQ0DA5hP7vYAAAAASUVORK5CYII=',
);

class _MockImageHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FakeHttpClient();
}

class _FakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeHttpClientRequest();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _kTestPngBytes.length;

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
    return Stream<List<int>>.value(_kTestPngBytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _CuratedFakeArtistRepository implements ArtistRepository {
  final List<ArtistModel> artists;

  const _CuratedFakeArtistRepository(this.artists);

  @override
  List<String> getSupportedLanguages() => const [
        'Tamil',
        'Hindi',
        'English',
        'Telugu',
        'Malayalam',
        'Kannada',
        'Punjabi',
      ];

  @override
  Future<List<ArtistModel>> getPopularArtists({String? language}) async {
    if (language == null || ArtistModel.normalizeLanguage(language) == 'all') {
      return artists;
    }
    return artists.where((a) => a.matchesLanguage(language)).toList();
  }

  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    String? language,
  }) async {
    final q = query.trim().toLowerCase();
    return artists.where((a) {
      if (language != null &&
          ArtistModel.normalizeLanguage(language) != 'all' &&
          !a.matchesLanguage(language)) {
        return false;
      }
      return a.name.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async =>
      const [];

  @override
  Future<ArtistModel?> getArtistDetails(String artistId) async => null;

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];

  @override
  Future<List<ArtistTopTrack>> getArtistTopTracks(String artistId) async =>
      const [];
}

Future<List<FlutterErrorDetails>> _pumpOnboardingPage(
  WidgetTester tester, {
  required Size size,
  double dpr = 2.0,
  double textScale = 1.0,
  List<ArtistModel>? artists,
}) async {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final capturedErrors = <FlutterErrorDetails>[];
  final originalOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    capturedErrors.add(details);
    originalOnError?.call(details);
  };
  addTearDown(() => FlutterError.onError = originalOnError);

  final dataset = (artists ?? DeezerArtistRepository.staticCuratedArtists)
      .map((a) => ArtistModel(
            id: a.id,
            name: a.name,
            imageUrl: '',
            fanCount: a.fanCount,
            languages: a.languages,
            bio: a.bio,
          ))
      .toList();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        artistRepositoryProvider.overrideWithValue(
          _CuratedFakeArtistRepository(dataset),
        ),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            devicePixelRatio: dpr,
            textScaler: TextScaler.linear(textScale),
          ),
          child: const ArtistSelectionPage(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  return capturedErrors;
}

void main() {
  final oldHttpOverrides = HttpOverrides.current;
  setUpAll(() {
    HttpOverrides.global = _MockImageHttpOverrides();
  });
  tearDownAll(() {
    HttpOverrides.global = oldHttpOverrides;
  });

  group('Onboarding Artist Grid Responsive Breakpoints & Sizing', () {
    testWidgets(
        'adapts portrait diameters cleanly across 320dp, 360dp, 393dp, 412dp, 480dp, foldable, tablet, and desktop widths',
        (tester) async {
      final sampleArtists =
          DeezerArtistRepository.staticCuratedArtists.take(12).toList();

      // [width, height, expectedCols, minDiameter, maxDiameter]
      const cases = <(double, double, int, double, double)>[
        (320, 640, 3, 80, 90), // compact phone: avoids clipping while staying crisp
        (360, 780, 3, 94, 104), // compact-standard phone: >= 90dp
        (393, 852, 3, 108, 112), // standard phone: hits 108-116dp band
        (412, 915, 3, 110, 116), // large phone
        (480, 960, 3, 114, 116), // max 116dp mobile target
        (680, 840, 4, 108, 116), // unfolded foldable
        (768, 1024, 5, 108, 116), // tablet
        (1200, 900, 6, 96, 108), // desktop 6-col preserved
      ];

      for (final c in cases) {
        final (width, height, expectedCols, minDia, maxDia) = c;
        final errors = await _pumpOnboardingPage(
          tester,
          size: Size(width, height),
          artists: sampleArtists,
        );
        expect(errors, isEmpty,
            reason: 'Unexpected layout/overflow errors at ${width}x$height');

        final grid = tester.widget<GridView>(find.byType(GridView).first);
        final delegate =
            grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, expectedCols,
            reason: 'Expected $expectedCols columns at width $width');

        final firstAvatar =
            tester.widget<ArtistAvatar>(find.byType(ArtistAvatar).first);
        final diameter = firstAvatar.radius * 2;
        expect(diameter, greaterThanOrEqualTo(minDia),
            reason: 'Portrait too small at width $width ($diameter)');
        expect(diameter, lessThanOrEqualTo(maxDia),
            reason: 'Portrait too large at width $width ($diameter)');

        final avatarBox = tester.getSize(find.byType(ArtistAvatar).first);
        expect(avatarBox.width, closeTo(diameter, 0.1));
        expect(avatarBox.height, closeTo(diameter, 0.1));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        'handles 1.5x accessibility font scale, long 2-line names, and landscape orientations with zero RenderFlex overflow',
        (tester) async {
      const longNameArtists = [
        ArtistModel(
          id: 'spb',
          name: 'S. P. Balasubrahmanyam',
          imageUrl: '',
          languages: ['Tamil', 'Telugu', 'Hindi'],
          fanCount: 284432,
        ),
        ArtistModel(
          id: 'anirudh',
          name: 'Anirudh Ravichander',
          imageUrl: '',
          languages: ['Tamil', 'Telugu'],
          fanCount: 53583,
        ),
        ArtistModel(
          id: 'sana',
          name: 'Santhosh Narayanan',
          imageUrl: '',
          languages: ['Tamil', 'Telugu'],
          fanCount: 18500,
        ),
      ];

      // Compact 320dp width + 1.5x accessibility text scale
      final compactScaledErrors = await _pumpOnboardingPage(
        tester,
        size: const Size(320, 640),
        textScale: 1.5,
        artists: longNameArtists,
      );
      expect(compactScaledErrors, isEmpty);
      expect(find.textContaining('Balasubrahmanyam'), findsWidgets);
      expect(find.textContaining('listeners'), findsNothing);

      // Standard phone width + 1.5x text scale
      final phoneScaledErrors = await _pumpOnboardingPage(
        tester,
        size: const Size(393, 852),
        textScale: 1.5,
        artists: longNameArtists,
      );
      expect(phoneScaledErrors, isEmpty);

      // Landscape phone orientations
      for (final landscapeSize in const [Size(844, 390), Size(640, 360)]) {
        final landscapeErrors = await _pumpOnboardingPage(
          tester,
          size: landscapeSize,
          textScale: 1.2,
          artists: longNameArtists,
        );
        expect(landscapeErrors, isEmpty,
            reason: 'Overflow in landscape $landscapeSize');
      }
    });
  });

  group('Onboarding Selection Indicators, 5-9 Limits, Compact Filter & Scrolling', () {
    testWidgets(
        'renders Spotify-inspired Miee layout, #214ED6 selection ring/checkmark, 5-9 limits, compact language filter sheet, and preserves search/selection',
        (tester) async {
      final errors = await _pumpOnboardingPage(
        tester,
        size: const Size(412, 915),
        dpr: 2.5,
      );
      expect(errors, isEmpty);

      // Verify clean Spotify-inspired headline & absence of old form chrome
      expect(find.text('Choose 5 or more artists you like.'), findsOneWidget);
      expect(find.text('AUDIO SETUP'), findsNothing);
      expect(find.text('Step 2 of 3'), findsNothing);
      expect(find.textContaining('listeners'), findsNothing);

      final avatarFinder = find.byType(ArtistAvatar).first;
      final beforeAvatar = tester.widget<ArtistAvatar>(avatarFinder);
      final beforeBox = tester.getSize(avatarFinder);

      // Tap first artist (A. R. Rahman)
      await tester.tap(find.text('A. R. Rahman').first);
      await tester.pumpAndSettle();

      final afterAvatar = tester.widget<ArtistAvatar>(avatarFinder);
      final afterBox = tester.getSize(avatarFinder);
      expect(afterAvatar.radius, equals(beforeAvatar.radius));
      expect(afterBox, equals(beforeBox));
      expect(find.text('1 of 9 selected'), findsOneWidget);
      expect(find.text('Select 4 more artists to continue.'), findsOneWidget);

      // Continue CTA must remain disabled below 5
      ElevatedButton continueBtn() =>
          tester.widget<ElevatedButton>(find.byType(ElevatedButton).last);
      expect(continueBtn().onPressed, isNull);

      // Verify exact #214ED6 cobalt ring and checkmark icon exist
      final ringContainers = tester
          .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
          .where((c) {
        final deco = c.decoration;
        if (deco is BoxDecoration && deco.border is Border) {
          return (deco.border! as Border).top.color ==
              const Color(0xFF214ED6);
        }
        return false;
      });
      expect(ringContainers, isNotEmpty);

      // Badge positioned inside portrait stack cleanly with exact #214ED6 fill
      final positionedCheck = find.ancestor(
        of: find.byIcon(Icons.check_rounded),
        matching: find.byType(Positioned),
      );
      expect(positionedCheck, findsWidgets);
      final badgeContainerFinder = find.ancestor(
        of: find.descendant(
          of: positionedCheck,
          matching: find.byIcon(Icons.check_rounded),
        ),
        matching: find.byType(Container),
      );
      final hasCobaltBadge = tester
          .widgetList<Container>(badgeContainerFinder)
          .any((c) {
        final deco = c.decoration;
        return deco is BoxDecoration && deco.color == const Color(0xFF214ED6);
      });
      expect(hasCobaltBadge, isTrue);

      // Select artists 2-4 (still disabled), then 5th enables Continue
      for (final name in const [
        'Anirudh Ravichander',
        'Ilaiyaraaja',
        'Sid Sriram',
      ]) {
        final target = find.text(name).first;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      expect(find.text('4 of 9 selected'), findsOneWidget);
      expect(continueBtn().onPressed, isNull);

      final santhosh = find.text('Santhosh Narayanan').first;
      await tester.ensureVisible(santhosh);
      await tester.pumpAndSettle();
      await tester.tap(santhosh);
      await tester.pumpAndSettle();
      expect(find.text('5 of 9 selected'), findsOneWidget);
      expect(find.text('You can select up to 4 more artists.'), findsOneWidget);
      expect(continueBtn().onPressed, isNotNull);

      // Select artists 6-9, confirm 10th tap stays at 9, then deselect and replace
      for (final name in const [
        'Yuvan Shankar Raja',
        'Harris Jayaraj',
        'Hiphop Tamizha',
        'Vijay Antony',
      ]) {
        final target = find.text(name).first;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      expect(find.text('9 of 9 selected'), findsOneWidget);
      expect(
        find.text("You've selected the maximum number of artists."),
        findsOneWidget,
      );

      final tenth = find.text('G. V. Prakash Kumar').first;
      await tester.ensureVisible(tenth);
      await tester.pumpAndSettle();
      await tester.tap(tenth);
      await tester.pumpAndSettle();
      expect(find.text('9 of 9 selected'), findsOneWidget);

      // Deselect A. R. Rahman at 9 -> drops to 8, then select G. V. Prakash Kumar -> back to 9
      final arr = find.text('A. R. Rahman').first;
      await tester.ensureVisible(arr);
      await tester.pumpAndSettle();
      await tester.tap(arr);
      await tester.pumpAndSettle();
      expect(find.text('8 of 9 selected'), findsOneWidget);
      expect(find.text('You can select up to 1 more artist.'), findsOneWidget);

      await tester.ensureVisible(tenth);
      await tester.pumpAndSettle();
      await tester.tap(tenth);
      await tester.pumpAndSettle();
      expect(find.text('9 of 9 selected'), findsOneWidget);

      // Open compact language filter sheet, select Hindi, verify preservation & immediate grid update
      final filterBtn = find.byKey(const Key('language_filter_button'));
      await tester.ensureVisible(filterBtn);
      await tester.pumpAndSettle();
      await tester.tap(filterBtn);
      await tester.pumpAndSettle();
      expect(find.text('Filter by language'), findsOneWidget);
      await tester.tap(find.text('Hindi').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('9 of 9 selected'), findsOneWidget);
      expect(find.text('Arijit Singh'), findsWidgets);

      // Clear filter back to All
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('9 of 9 selected'), findsOneWidget);

      // Search inside catalogue and scroll smoothly
      await tester.enterText(find.byType(TextField), 'Rahman');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('A. R. Rahman'), findsWidgets);

      // Clear search and scroll catalogue cleanly without errors
      await tester.enterText(find.byType(TextField), '');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('ArtistAvatar DPR-Aware Decoding & Bounds', () {
    testWidgets(
        'scales image decode cacheWidth/cacheHeight to devicePixelRatio with BoxFit.cover, ClipOval, and 512px upper cap',
        (tester) async {
      const testUrl =
          'https://cdn-images.dzcdn.net/images/artist/bd34315ef977a62a9e28c1ab19bb8ac4/500x500-000000-80-0-0.jpg';

      // Verify 116dp portrait (radius 58) at 2.5x -> 290px, and 4.0x -> 464px (<= 512px cap)
      for (final dpr in const [1.0, 2.5, 3.0, 4.0]) {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: const Size(412, 915),
              devicePixelRatio: dpr,
            ),
            child: const Directionality(
              textDirection: TextDirection.ltr,
              child: Center(
                child: ArtistAvatar(
                  name: 'A. R. Rahman',
                  imageUrl: testUrl,
                  radius: 58,
                ),
              ),
            ),
          ),
        );

        expect(find.byType(ClipOval), findsOneWidget);
        final imageWidget = tester.widget<Image>(find.byType(Image));
        expect(imageWidget.fit, BoxFit.cover);
        expect(imageWidget.filterQuality, FilterQuality.medium);
        expect(imageWidget.gaplessPlayback, isTrue);

        final resizeProvider = imageWidget.image as ResizeImage;
        final expectedScale = dpr < 1.5 ? 1.5 : dpr;
        final expectedPx = (116 * expectedScale).round().clamp(64, 512);
        expect(resizeProvider.width, equals(expectedPx));
        expect(resizeProvider.height, equals(expectedPx));
        expect(resizeProvider.width, lessThanOrEqualTo(512));
      }
    });
  });
}
