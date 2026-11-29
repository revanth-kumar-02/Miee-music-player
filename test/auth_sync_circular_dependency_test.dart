import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:Miee/core/sync/network_monitor.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/core/sync/sync_manager.dart';
import 'package:Miee/features/auth/presentation/auth_controller.dart';

class _FakeNetworkMonitor implements NetworkMonitor {
  final _ctrl = StreamController<bool>.broadcast();

  @override
  Future<bool> get isConnected async => false;

  @override
  Stream<bool> get onConnectivityChanged => _ctrl.stream;

  void close() {
    _ctrl.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_auth_sync_cycle_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
    await Hive.openBox<dynamic>(HiveBoxes.offlineQueue);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'AuthController synchronous transition does not throw CircularDependencyError with SyncManager',
    () async {
      final logs = <String>[];
      final oldDebugPrint = debugPrint;
      debugPrint = (String? msg, {int? wrapWidth}) {
        if (msg != null) logs.add(msg);
      };

      final container = ProviderContainer(
        overrides: [
          networkMonitorProvider.overrideWithValue(_FakeNetworkMonitor()),
        ],
      );

      // Simulate triggering _handleAuthenticatedUser immediately during provider read
      final controller = container.read(authControllerProvider.notifier);
      unawaited(controller.handleAuthenticatedUserForTesting('user_123'));

      // Also eagerly construct SyncManager inside the same turn
      container.read(syncManagerProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      debugPrint = oldDebugPrint;
      container.dispose();

      expect(
        logs.any((l) => l.contains('CircularDependencyError')),
        isFalse,
        reason: 'AuthController logged CircularDependencyError: $logs',
      );
      expect(
        Hive.box<dynamic>(HiveBoxes.preferences)
            .get(PreferenceKeys.lastSignedInUserId),
        equals('user_123'),
      );
    },
  );
}
