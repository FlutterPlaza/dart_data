import 'dart:async';

import 'package:dart_data/src/sync/sync_status.dart';
import 'package:test/test.dart';

void main() {
  group('SyncStatus', () {
    test('default values', () {
      const status = SyncStatus();

      expect(status.state, SyncState.idle);
      expect(status.pendingOperations, 0);
      expect(status.lastSyncedAt, isNull);
      expect(status.errorMessage, isNull);
      expect(status.conflictedRecords, isEmpty);
    });

    test('copyWith modifies fields', () {
      const status = SyncStatus();
      final now = DateTime.now();

      final modified = status.copyWith(
        state: SyncState.syncing,
        pendingOperations: 5,
        lastSyncedAt: now,
        errorMessage: 'test error',
        conflictedRecords: ['record-1', 'record-2'],
      );

      expect(modified.state, SyncState.syncing);
      expect(modified.pendingOperations, 5);
      expect(modified.lastSyncedAt, now);
      expect(modified.errorMessage, 'test error');
      expect(modified.conflictedRecords, ['record-1', 'record-2']);
    });

    test('copyWith preserves unmodified fields', () {
      final now = DateTime.now();
      final status = SyncStatus(
        state: SyncState.error,
        pendingOperations: 3,
        lastSyncedAt: now,
        errorMessage: 'network error',
        conflictedRecords: const ['r-1'],
      );

      final modified = status.copyWith(state: SyncState.syncing);

      expect(modified.state, SyncState.syncing);
      expect(modified.pendingOperations, 3);
      expect(modified.lastSyncedAt, now);
      expect(modified.errorMessage, 'network error');
      expect(modified.conflictedRecords, ['r-1']);
    });
  });

  group('SyncStatusNotifier', () {
    late SyncStatusNotifier notifier;

    setUp(() {
      notifier = SyncStatusNotifier();
    });

    tearDown(() {
      notifier.dispose();
    });

    test('initial status is default', () {
      expect(notifier.current.state, SyncState.idle);
      expect(notifier.current.pendingOperations, 0);
      expect(notifier.current.lastSyncedAt, isNull);
      expect(notifier.current.errorMessage, isNull);
      expect(notifier.current.conflictedRecords, isEmpty);
    });

    test('update changes status', () {
      notifier.update(
        (s) => s.copyWith(state: SyncState.syncing, pendingOperations: 10),
      );

      expect(notifier.current.state, SyncState.syncing);
      expect(notifier.current.pendingOperations, 10);
    });

    test('stream emits on update', () async {
      final future = notifier.stream.first;

      notifier.update((s) => s.copyWith(state: SyncState.syncing));

      final emitted = await future;
      expect(emitted.state, SyncState.syncing);
    });

    test('stream emits multiple updates', () async {
      final collected = <SyncStatus>[];
      final subscription = notifier.stream.listen(collected.add);

      notifier.update((s) => s.copyWith(state: SyncState.syncing));
      notifier.update((s) => s.copyWith(state: SyncState.synced));
      notifier.update((s) => s.copyWith(state: SyncState.idle));

      // Allow microtasks to complete
      await Future<void>.delayed(Duration.zero);

      expect(collected.length, 3);
      expect(collected[0].state, SyncState.syncing);
      expect(collected[1].state, SyncState.synced);
      expect(collected[2].state, SyncState.idle);

      await subscription.cancel();
    });

    test('dispose closes stream', () async {
      notifier.dispose();

      expect(notifier.stream.listen((_) {}).asFuture<void>(), completes);
    });
  });
}
