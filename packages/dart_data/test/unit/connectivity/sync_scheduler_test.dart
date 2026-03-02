import 'dart:async';

import 'package:dart_data/src/connectivity/connectivity_monitor.dart';
import 'package:dart_data/src/connectivity/sync_scheduler.dart';
import 'package:test/test.dart';

void main() {
  group('SyncScheduler - Connectivity Trigger', () {
    late SimpleConnectivityMonitor monitor;
    late int syncCount;
    late SyncScheduler scheduler;

    setUp(() {
      monitor = SimpleConnectivityMonitor();
      syncCount = 0;
    });

    tearDown(() {
      scheduler.dispose();
      monitor.dispose();
    });

    test(
      'triggers sync when connectivity changes from offline to online',
      () async {
        // Start online, then go offline, then back online.
        scheduler = SyncScheduler(
          connectivityMonitor: monitor,
          onSyncRequested: () => syncCount++,
          config: const SyncSchedulerConfig(
            syncOnLocalWrite: false,
            periodicSync: false,
          ),
        );
        scheduler.start();

        // Go offline first.
        monitor.setOnline(false);
        await Future<void>.delayed(Duration.zero);
        expect(syncCount, 0);

        // Come back online - should trigger sync.
        monitor.setOnline(true);
        await Future<void>.delayed(Duration.zero);
        expect(syncCount, 1);
      },
    );

    test('does not trigger sync when going from online to offline', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnLocalWrite: false,
          periodicSync: false,
        ),
      );
      scheduler.start();

      monitor.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      expect(syncCount, 0);
    });

    test('does not trigger when syncOnConnectivityChange is false', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: false,
          syncOnLocalWrite: false,
          periodicSync: false,
        ),
      );
      scheduler.start();

      monitor.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      monitor.setOnline(true);
      await Future<void>.delayed(Duration.zero);

      expect(syncCount, 0);
    });

    test('does not trigger when paused (but queues for resume)', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnLocalWrite: false,
          periodicSync: false,
        ),
      );
      scheduler.start();
      scheduler.pause();

      // Offline then online while paused.
      monitor.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      monitor.setOnline(true);
      await Future<void>.delayed(Duration.zero);

      expect(syncCount, 0);

      // Resume should fire the queued sync.
      scheduler.resume();
      expect(syncCount, 1);
    });
  });

  group('SyncScheduler - Local Write Trigger', () {
    late SimpleConnectivityMonitor monitor;
    late int syncCount;
    late SyncScheduler scheduler;

    setUp(() {
      monitor = SimpleConnectivityMonitor();
      syncCount = 0;
    });

    tearDown(() {
      scheduler.dispose();
      monitor.dispose();
    });

    test('triggers sync after debounce period on local write', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: false,
          syncOnLocalWrite: true,
          writeDebounceDuration: Duration(milliseconds: 50),
          periodicSync: false,
        ),
      );
      scheduler.start();

      scheduler.notifyLocalWrite();
      expect(syncCount, 0, reason: 'should not fire immediately');

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(syncCount, 1);
    });

    test('debounces multiple rapid writes into single sync', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: false,
          syncOnLocalWrite: true,
          writeDebounceDuration: Duration(milliseconds: 50),
          periodicSync: false,
        ),
      );
      scheduler.start();

      // Rapid writes within the debounce window.
      scheduler.notifyLocalWrite();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      scheduler.notifyLocalWrite();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      scheduler.notifyLocalWrite();

      // Wait for debounce to expire.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(syncCount, 1, reason: 'should debounce into a single sync');
    });

    test('does not trigger when syncOnLocalWrite is false', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: false,
          syncOnLocalWrite: false,
          periodicSync: false,
        ),
      );
      scheduler.start();

      scheduler.notifyLocalWrite();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(syncCount, 0);
    });

    test('does not trigger when paused (but queues for resume)', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: false,
          syncOnLocalWrite: true,
          writeDebounceDuration: Duration(milliseconds: 50),
          periodicSync: false,
        ),
      );
      scheduler.start();
      scheduler.pause();

      scheduler.notifyLocalWrite();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(syncCount, 0);

      scheduler.resume();
      expect(syncCount, 1);
    });
  });

  group('SyncScheduler - Periodic Trigger', () {
    late SimpleConnectivityMonitor monitor;
    late int syncCount;
    late SyncScheduler scheduler;

    setUp(() {
      monitor = SimpleConnectivityMonitor();
      syncCount = 0;
    });

    tearDown(() {
      scheduler.dispose();
      monitor.dispose();
    });

    test(
      'triggers sync at configured interval when periodicSync is true',
      () async {
        scheduler = SyncScheduler(
          connectivityMonitor: monitor,
          onSyncRequested: () => syncCount++,
          config: const SyncSchedulerConfig(
            syncOnConnectivityChange: false,
            syncOnLocalWrite: false,
            periodicSync: true,
            periodicSyncInterval: Duration(milliseconds: 50),
          ),
        );
        scheduler.start();

        // Wait for at least 2 intervals.
        await Future<void>.delayed(const Duration(milliseconds: 130));
        expect(syncCount, greaterThanOrEqualTo(2));
      },
    );

    test('does not trigger when periodicSync is false', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: false,
          syncOnLocalWrite: false,
          periodicSync: false,
        ),
      );
      scheduler.start();

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(syncCount, 0);
    });

    test('stops periodic sync when stopped', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: false,
          syncOnLocalWrite: false,
          periodicSync: true,
          periodicSyncInterval: Duration(milliseconds: 50),
        ),
      );
      scheduler.start();

      // Wait for one tick.
      await Future<void>.delayed(const Duration(milliseconds: 70));
      final countAfterFirstTick = syncCount;
      expect(countAfterFirstTick, greaterThanOrEqualTo(1));

      scheduler.stop();

      // Wait for another interval; count should not increase.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(syncCount, countAfterFirstTick);
    });

    test('does not trigger when paused (but queues for resume)', () async {
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: false,
          syncOnLocalWrite: false,
          periodicSync: true,
          periodicSyncInterval: Duration(milliseconds: 50),
        ),
      );
      scheduler.start();
      scheduler.pause();

      await Future<void>.delayed(const Duration(milliseconds: 130));
      expect(syncCount, 0);

      scheduler.resume();
      expect(syncCount, 1, reason: 'should fire once for queued events');
    });
  });

  group('SyncScheduler - Pause/Resume', () {
    late SimpleConnectivityMonitor monitor;
    late int syncCount;
    late SyncScheduler scheduler;

    setUp(() {
      monitor = SimpleConnectivityMonitor();
      syncCount = 0;
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: true,
          syncOnLocalWrite: true,
          writeDebounceDuration: Duration(milliseconds: 50),
          periodicSync: false,
        ),
      );
    });

    tearDown(() {
      scheduler.dispose();
      monitor.dispose();
    });

    test('pause prevents all triggers from firing', () async {
      scheduler.start();
      scheduler.pause();

      // Connectivity trigger.
      monitor.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      monitor.setOnline(true);
      await Future<void>.delayed(Duration.zero);

      // Local write trigger.
      scheduler.notifyLocalWrite();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(syncCount, 0);
    });

    test('resume triggers sync if any events occurred during pause', () async {
      scheduler.start();
      scheduler.pause();

      // Trigger while paused.
      monitor.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      monitor.setOnline(true);
      await Future<void>.delayed(Duration.zero);

      expect(syncCount, 0);

      scheduler.resume();
      expect(syncCount, 1);
    });

    test('resume does not trigger if no events during pause', () {
      scheduler.start();
      scheduler.pause();
      scheduler.resume();
      expect(syncCount, 0);
    });

    test('isPaused reports correctly', () {
      expect(scheduler.isPaused, isFalse);
      scheduler.pause();
      expect(scheduler.isPaused, isTrue);
      scheduler.resume();
      expect(scheduler.isPaused, isFalse);
    });
  });

  group('SyncScheduler - Lifecycle', () {
    late SimpleConnectivityMonitor monitor;
    late int syncCount;
    late SyncScheduler scheduler;

    setUp(() {
      monitor = SimpleConnectivityMonitor();
      syncCount = 0;
      scheduler = SyncScheduler(
        connectivityMonitor: monitor,
        onSyncRequested: () => syncCount++,
        config: const SyncSchedulerConfig(
          syncOnConnectivityChange: true,
          syncOnLocalWrite: true,
          writeDebounceDuration: Duration(milliseconds: 50),
          periodicSync: false,
        ),
      );
    });

    tearDown(() {
      scheduler.dispose();
      monitor.dispose();
    });

    test('start begins listening to all configured triggers', () async {
      scheduler.start();

      // Connectivity trigger should work.
      monitor.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      monitor.setOnline(true);
      await Future<void>.delayed(Duration.zero);
      expect(syncCount, 1);

      // Local write trigger should work.
      scheduler.notifyLocalWrite();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(syncCount, 2);
    });

    test('stop halts all triggers', () async {
      scheduler.start();
      scheduler.stop();

      // Connectivity trigger should not work.
      monitor.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      monitor.setOnline(true);
      await Future<void>.delayed(Duration.zero);

      // Local write trigger should not work.
      scheduler.notifyLocalWrite();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(syncCount, 0);
    });

    test('dispose cleans up all resources', () async {
      scheduler.start();
      scheduler.dispose();

      // Nothing should fire after dispose.
      monitor.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      monitor.setOnline(true);
      await Future<void>.delayed(Duration.zero);

      scheduler.notifyLocalWrite();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(syncCount, 0);
    });

    test('isRunning reports correctly', () {
      expect(scheduler.isRunning, isFalse);
      scheduler.start();
      expect(scheduler.isRunning, isTrue);
      scheduler.stop();
      expect(scheduler.isRunning, isFalse);
    });
  });
}
