import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:Miee/core/audio/audio_handler.dart';
import 'package:Miee/core/audio/playback_state.dart' as pb;
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/media/providers/media_providers.dart';
import 'package:Miee/features/playlists/providers/playlist_providers.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';
import 'package:Miee/features/profile/presentation/profile_controller.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/settings/domain/settings_model.dart';
import 'package:Miee/features/settings/presentation/settings_controller.dart';
import 'package:Miee/features/settings/presentation/settings_page.dart';
import 'package:Miee/features/legal/presentation/legal_document_page.dart';
import 'package:Miee/features/about/presentation/miee_dedication_page.dart';
import 'package:Miee/shared/models/track.dart';

class MockFavoritesNotifier extends StateNotifier<List<Track>>
    implements FavoritesNotifier {
  MockFavoritesNotifier() : super([]);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MockSearchHistoryNotifier extends StateNotifier<List<String>>
    implements SearchHistoryNotifier {
  MockSearchHistoryNotifier() : super([]);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeProfileController extends StateNotifier<ProfileModel>
    implements ProfileController {
  FakeProfileController() : super(ProfileModel.defaultProfile());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakePlaylistController extends StateNotifier<PlaylistsState>
    implements PlaylistController {
  FakePlaylistController() : super(const PlaylistsState(playlists: []));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeSettingsController extends StateNotifier<SettingsModel>
    implements SettingsController {
  FakeSettingsController() : super(const SettingsModel());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeMediaLibraryService extends StateNotifier<MediaLibraryState>
    implements MediaLibraryService {
  FakeMediaLibraryService() : super(MediaLibraryState.initial());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakePlayerController extends StateNotifier<pb.PlaybackState>
    implements PlayerController {
  FakePlayerController(super.state);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget createSettingsScreen() {
  return ProviderScope(
    overrides: [
      audioHandlerProvider.overrideWithValue(MieeAudioHandler()),
      playerControllerProvider.overrideWith(
        (ref) => FakePlayerController(const pb.PlaybackState(status: pb.PlaybackStatus.idle)),
      ),
      favoritesProvider.overrideWith((ref) => MockFavoritesNotifier()),
      searchHistoryProvider.overrideWith((ref) => MockSearchHistoryNotifier()),
      profileProvider.overrideWith((ref) => FakeProfileController()),
      playlistControllerProvider.overrideWith((ref) => FakePlaylistController()),
      settingsControllerProvider.overrideWith((ref) => FakeSettingsController()),
      mediaLibraryServiceProvider.overrideWith((ref) => FakeMediaLibraryService()),
      currentUserProfileProvider.overrideWith((ref) => null),
      currentAuthUserProvider.overrideWith((ref) => null),
    ],
    child: const MaterialApp(
      home: SettingsPage(),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('SettingsPage renders About Miee with Version 2.0.0 and all legal entries',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(createSettingsScreen());
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Contact Support'),
      200.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Verify About Miee header & understated note tile
    expect(find.text('About Miee'), findsNWidgets(2));
    expect(find.text('A quiet note on how this space came to be'), findsOneWidget);

    // Verify Version 2.0.0
    expect(find.text('Miee Version'), findsOneWidget);
    expect(find.text('v2.0.0 (Build 2) • Production Release'), findsOneWidget);

    // Verify Open Source Licenses tile
    expect(find.text('Open Source Licenses'), findsOneWidget);
    expect(find.text('Review third-party library notices and license terms'), findsOneWidget);

    // Verify Privacy Policy tile
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Review data handling, cloud sync, and user rights'), findsOneWidget);

    // Verify Terms of Service tile
    expect(find.text('Terms of Service'), findsOneWidget);
    expect(find.text('Review conditions of usage, content rights, and disclaimers'), findsOneWidget);

    // Verify Contact Support tile
    expect(find.text('Contact Support'), findsOneWidget);
    expect(find.text('imposterz.rev02@gmail.com'), findsOneWidget);
  });

  testWidgets('Tapping Privacy Policy opens full in-app LegalDocumentPage', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(createSettingsScreen());
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Privacy Policy'),
      200.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Tap Privacy Policy
    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();

    // Verify LegalDocumentPage is pushed
    expect(find.byType(LegalDocumentPage), findsOneWidget);
    expect(find.text('Legal & Release Info'), findsOneWidget);
    expect(find.text('1. Introduction & Local-First Scope'), findsOneWidget);
    expect(find.text('6. Zero Analytics & Zero Advertising'), findsOneWidget);

    // Pop back
    final backBtn = find.byTooltip('Back');
    expect(backBtn, findsOneWidget);
    await tester.tap(backBtn);
    await tester.pumpAndSettle();
  });

  testWidgets('Tapping Terms of Service opens full in-app LegalDocumentPage', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(createSettingsScreen());
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Terms of Service'),
      200.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Tap Terms of Service
    await tester.tap(find.text('Terms of Service'));
    await tester.pumpAndSettle();

    // Verify LegalDocumentPage is pushed with Terms tab
    expect(find.byType(LegalDocumentPage), findsOneWidget);
    expect(find.text('1. Acceptance of Terms'), findsOneWidget);
    expect(find.text('3. User Responsibilities & Acceptable Use'), findsOneWidget);

    // Pop back
    final backBtn = find.byTooltip('Back');
    expect(backBtn, findsOneWidget);
    await tester.tap(backBtn);
    await tester.pumpAndSettle();
  });

  testWidgets('Tapping Open Source Licenses opens full in-app LegalDocumentPage with search',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(createSettingsScreen());
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Open Source Licenses'),
      200.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Tap Open Source Licenses
    await tester.tap(find.text('Open Source Licenses'));
    await tester.pumpAndSettle();

    // Verify LegalDocumentPage is pushed with Licenses tab
    expect(find.byType(LegalDocumentPage), findsOneWidget);
    expect(find.text('Direct (19)'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    // Pop back
    final backBtn = find.byTooltip('Back');
    expect(backBtn, findsOneWidget);
    await tester.tap(backBtn);
    await tester.pumpAndSettle();
  });

  testWidgets('Tapping Miee Version opens full in-app LegalDocumentPage with About tab',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(createSettingsScreen());
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Miee Version'),
      200.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Tap Miee Version
    await tester.tap(find.text('Miee Version'));
    await tester.pumpAndSettle();

    // Verify LegalDocumentPage is pushed with About tab
    expect(find.byType(LegalDocumentPage), findsOneWidget);
    expect(find.text('Version 2.0.0 (Build 2) • Production Release'), findsOneWidget);
    expect(find.text('Version Overview'), findsOneWidget);
  });

  testWidgets('Tapping About Miee note opens dedicated MieeDedicationPage with exact copy and back navigation',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(createSettingsScreen());
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('A quiet note on how this space came to be'),
      200.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Tap the understated note tile
    await tester.tap(find.text('A quiet note on how this space came to be'));
    await tester.pumpAndSettle();

    // Verify MieeDedicationPage is pushed full-screen
    expect(find.byType(MieeDedicationPage), findsOneWidget);

    // Verify opening headline
    expect(find.text('Some names are more than names.'), findsOneWidget);

    // Verify exact pacing and body copy
    expect(
      find.text(
        'Miee carries the name of someone who will always have a special place in my heart. It is a name connected to moments, memories and a person I could never consider ordinary.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Things may not always remain the way they once were, and life can take people in different directions. Still, the memories we share and the meaning someone brings into our lives don\'t simply disappear. Some feelings remain special, even as everything around them changes.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'And that\'s what makes this name so special to me. I wanted it to become part of something beyond my own story. Miee is now a space for everyone, but its beginning will always remain personal.',
      ),
      findsOneWidget,
    );

    // Verify callout box line
    expect(
      find.text(
        'A name, a memory, and a feeling I\'ll always keep close that made to live on in music.',
      ),
      findsOneWidget,
    );

    // Verify closing whisper line
    expect(
      find.text('Some stories don\'t need to be told to be remembered.'),
      findsOneWidget,
    );

    // Verify Android / App bar back navigation returns cleanly
    final backBtn = find.byTooltip('Back');
    expect(backBtn, findsOneWidget);
    await tester.tap(backBtn);
    await tester.pumpAndSettle();

    // Back on SettingsPage
    expect(find.byType(MieeDedicationPage), findsNothing);
    expect(find.byType(SettingsPage), findsOneWidget);
  });
}
