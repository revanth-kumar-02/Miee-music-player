import 'package:Miee/app/theme/app_colors.dart';
import 'package:Miee/features/social/data/social_repository.dart';
import 'package:Miee/features/social/domain/room_invitation_overlay_model.dart';
import 'package:Miee/features/social/presentation/widgets/room_invitation_overlay.dart';
import 'package:Miee/features/social/providers/room_invitation_overlay_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSocialRepository extends SocialRepository {
  final List<String> respondCalls = [];
  final List<String> markedReadIds = [];
  final Map<String, RoomInvitationDetails?> detailsById = {};
  Map<String, dynamic> acceptResponse = const {
    'status': 'accepted',
    'room_id': 'room_1',
    'join_code': 'ABC123',
    'room_name': 'Late Night Tamil',
  };
  Object? respondError;

  @override
  Future<RoomInvitationDetails?> getRoomInvitationDetails(
    String invitationId, {
    String? notificationId,
    String? fallbackTitle,
    String? fallbackActorId,
  }) async {
    return detailsById[invitationId];
  }

  @override
  Future<Map<String, dynamic>> respondRoomInvitation({
    required String invitationId,
    required String action,
  }) async {
    respondCalls.add('$invitationId:$action');
    if (respondError != null) throw respondError!;
    if (action == 'accept') return acceptResponse;
    return {'status': action};
  }

  @override
  Future<void> markNotificationRead(String notificationId) async {
    markedReadIds.add(notificationId);
  }
}

RoomInvitationDetails _sampleInvite({
  String id = 'inv_1',
  String? notificationId = 'notif_1',
  String roomId = 'room_1',
  String hostName = 'Asha',
  String? hostUsername = 'asha',
  String roomName = 'Late Night Tamil',
  int? listenerCount = 3,
  String roomStatus = 'active',
  String status = 'pending',
  DateTime? expiresAt,
  String? trackTitle = 'Monica',
  String? trackArtist = 'Anirudh Ravichander',
  bool? isTrackPlaying = true,
}) {
  return RoomInvitationDetails(
    invitationId: id,
    notificationId: notificationId,
    roomId: roomId,
    hostId: 'host_1',
    hostDisplayName: hostName,
    hostUsername: hostUsername,
    roomName: roomName,
    listenerCount: listenerCount,
    roomStatus: roomStatus,
    status: status,
    expiresAt: expiresAt,
    currentTrackTitle: trackTitle,
    currentTrackArtist: trackArtist,
    isTrackPlaying: isTrackPlaying,
  );
}

Widget _wrapCard(
  Widget child, {
  Brightness brightness = Brightness.light,
  Size size = const Size(412, 915),
}) {
  final tokens = brightness == Brightness.dark
      ? MieeSemanticColors.dark
      : MieeSemanticColors.light;
  final theme = ThemeData(
    brightness: brightness,
    extensions: [tokens],
  );
  return MaterialApp(
    theme: theme,
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(
        body: Center(child: child),
      ),
    ),
  );
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 21, 8, 0, 0);

  group('RoomInvitationOverlayNotifier', () {
    test('enqueues valid invitation and deduplicates duplicate events',
        () async {
      final repo = _FakeSocialRepository();
      final inv = _sampleInvite(
        expiresAt: fixedNow.add(const Duration(hours: 1)),
      );
      repo.detailsById['inv_1'] = inv;

      final notifier = RoomInvitationOverlayNotifier(
        socialRepo: repo,
        joinRoomByCode: (_) async => 'room_1',
        now: () => fixedNow,
      );

      await notifier.enqueueById('inv_1');
      // Duplicate realtime or notification event must not re-enqueue.
      await notifier.enqueueById('inv_1');
      notifier.enqueueDirect(inv);

      expect(notifier.state.current?.invitationId, 'inv_1');
      expect(notifier.state.queue, isEmpty);
    });

    test('queues multiple invitations without overlapping', () {
      final repo = _FakeSocialRepository();
      final notifier = RoomInvitationOverlayNotifier(
        socialRepo: repo,
        joinRoomByCode: (_) async => 'room_1',
        now: () => fixedNow,
      );

      notifier.enqueueDirect(_sampleInvite(id: 'inv_1', roomName: 'Room A'));
      notifier.enqueueDirect(_sampleInvite(id: 'inv_2', roomName: 'Room B'));

      expect(notifier.state.current?.invitationId, 'inv_1');
      expect(notifier.state.queue.length, 1);
      expect(notifier.state.queue.first.invitationId, 'inv_2');

      notifier.dismissCurrent();
      expect(notifier.state.current?.invitationId, 'inv_2');
      expect(notifier.state.queue, isEmpty);
    });

    test('dismiss does not decline server-side and suppresses re-appearance',
        () {
      final repo = _FakeSocialRepository();
      final inv = _sampleInvite(id: 'inv_1');
      final notifier = RoomInvitationOverlayNotifier(
        socialRepo: repo,
        joinRoomByCode: (_) async => 'room_1',
        now: () => fixedNow,
      );

      notifier.enqueueDirect(inv);
      notifier.dismissCurrent();

      expect(repo.respondCalls, isEmpty);
      expect(notifier.state.current, isNull);

      // Same invitation should not pop up again automatically.
      notifier.enqueueDirect(inv);
      expect(notifier.state.current, isNull);
    });

    test('joinCurrent accepts invitation, marks read, and joins room',
        () async {
      final repo = _FakeSocialRepository();
      String? joinedCode;
      final notifier = RoomInvitationOverlayNotifier(
        socialRepo: repo,
        joinRoomByCode: (code) async {
          joinedCode = code;
          return 'room_1';
        },
        now: () => fixedNow,
      );

      notifier.enqueueDirect(_sampleInvite(id: 'inv_1', notificationId: 'n_1'));
      final ok = await notifier.joinCurrent();

      expect(ok, isTrue);
      expect(repo.respondCalls, ['inv_1:accept']);
      expect(repo.markedReadIds, ['n_1']);
      expect(joinedCode, 'ABC123');
      expect(notifier.state.current, isNull);
    });

    test('declineCurrent calls backend decline and clears overlay', () async {
      final repo = _FakeSocialRepository();
      final notifier = RoomInvitationOverlayNotifier(
        socialRepo: repo,
        joinRoomByCode: (_) async => 'room_1',
        now: () => fixedNow,
      );

      notifier.enqueueDirect(_sampleInvite(id: 'inv_1', notificationId: 'n_1'));
      final ok = await notifier.declineCurrent();

      expect(ok, isTrue);
      expect(repo.respondCalls, ['inv_1:decline']);
      expect(repo.markedReadIds, ['n_1']);
      expect(notifier.state.current, isNull);
    });

    test(
        'expired and cancelled invitations are ignored unsolicited and blocked on join',
        () async {
      final repo = _FakeSocialRepository();
      final notifier = RoomInvitationOverlayNotifier(
        socialRepo: repo,
        joinRoomByCode: (_) async => 'room_1',
        now: () => fixedNow,
      );

      final expired = _sampleInvite(
        id: 'inv_exp',
        expiresAt: fixedNow.subtract(const Duration(minutes: 5)),
      );
      final cancelled = _sampleInvite(
        id: 'inv_cancel',
        status: 'cancelled',
      );

      notifier.enqueueDirect(expired);
      notifier.enqueueDirect(cancelled);
      expect(notifier.state.current, isNull);

      // When tapped explicitly by user, show with reason and block join.
      notifier.enqueueDirect(expired, fromUserTap: true);
      expect(notifier.state.current?.invitationId, 'inv_exp');
      final joined = await notifier.joinCurrent();
      expect(joined, isFalse);
      expect(notifier.state.errorMessage, contains('expired'));
      expect(repo.respondCalls, isEmpty);
    });

    test('parseTitleFallback extracts host and room names safely', () {
      final parsed = RoomInvitationDetails.parseTitleFallback(
        'Karthik invited you to "Evening Lo-Fi"',
      );
      expect(parsed.hostName, 'Karthik');
      expect(parsed.roomName, 'Evening Lo-Fi');

      final empty = RoomInvitationDetails.parseTitleFallback(null);
      expect(empty.hostName, 'A friend');
      expect(empty.roomName, 'Miee Jam');
    });
  });

  group('RoomInvitationCard UI', () {
    testWidgets('renders full invitation content in light theme',
        (tester) async {
      await tester.pumpWidget(
        _wrapCard(
          RoomInvitationCard(
            invitation: _sampleInvite(),
            now: fixedNow,
            onJoin: () {},
            onDecline: () {},
            onDismiss: () {},
          ),
          brightness: Brightness.light,
        ),
      );

      expect(find.text('Room Invitation'), findsOneWidget);
      expect(find.text("You've been invited to a Miee Jam"), findsOneWidget);
      expect(find.text('Listen together in a real-time room.'), findsOneWidget);
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('@asha invited you'), findsOneWidget);
      expect(find.text('Late Night Tamil'), findsOneWidget);
      expect(find.text('3 listeners'), findsOneWidget);
      expect(find.text('Live'), findsOneWidget);
      expect(find.text('Monica'), findsOneWidget);
      expect(find.text('Anirudh Ravichander'), findsOneWidget);
      expect(find.text('Join Room'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
    });

    testWidgets('renders cleanly without optional track or listener metadata',
        (tester) async {
      await tester.pumpWidget(
        _wrapCard(
          RoomInvitationCard(
            invitation: _sampleInvite(
              hostUsername: null,
              listenerCount: null,
              trackTitle: null,
              trackArtist: null,
              isTrackPlaying: null,
            ),
            now: fixedNow,
            onJoin: () {},
            onDecline: () {},
            onDismiss: () {},
          ),
          brightness: Brightness.dark,
        ),
      );

      expect(find.text('Invited you to join'), findsOneWidget);
      expect(find.text('Late Night Tamil'), findsOneWidget);
      expect(find.text('Monica'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('disables Join Room button for expired invitation',
        (tester) async {
      await tester.pumpWidget(
        _wrapCard(
          RoomInvitationCard(
            invitation: _sampleInvite(
              expiresAt: fixedNow.subtract(const Duration(minutes: 1)),
            ),
            now: fixedNow,
            onJoin: () {},
            onDecline: () {},
            onDismiss: () {},
          ),
        ),
      );

      expect(find.text('This room invitation has expired.'), findsOneWidget);
      final btn = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
      expect(btn.onPressed, isNull);
    });

    testWidgets('does not overflow on small screen (320x568) in dark mode',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapCard(
          RoomInvitationCard(
            invitation: _sampleInvite(),
            now: fixedNow,
            onJoin: () {},
            onDecline: () {},
            onDismiss: () {},
          ),
          brightness: Brightness.dark,
          size: const Size(320, 568),
        ),
      );

      expect(find.text('Join Room'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
