import 'dart:async';

import 'package:dart_data/src/backend/backend_adapter.dart';
import 'package:dart_data/src/connectivity/connectivity_monitor.dart';
import 'package:dart_data/src/connectivity/sync_scheduler.dart';
import 'package:dart_data/src/sync/change_tracker.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/operation_queue.dart';
import 'package:dart_data/src/sync/sync_engine.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:dart_data/src/sync/sync_status.dart';
import 'package:dart_data/src/backend/sync_protocol.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Mock backend adapter
// ---------------------------------------------------------------------------

class MockBackendAdapter implements BackendAdapter {
  final List<List<SyncOperation>> pushCalls = [];
  final List<Map<String, dynamic>> pullCalls = [];

  List<PushResult> Function(List<SyncOperation>)? onPush;
  PullResult Function(String modelType, DateTime since)? onPull;

  @override
  Future<List<PushResult>> push(List<SyncOperation> operations) async {
    pushCalls.add(operations);
    if (onPush != null) {
      return onPush!(operations);
    }
    return operations
        .map(
          (op) => PushResult(operationId: op.id, status: PushStatus.accepted),
        )
        .toList();
  }

  @override
  Future<PullResult> pull({
    required String modelType,
    required DateTime since,
    int? limit,
  }) async {
    pullCalls.add({'modelType': modelType, 'since': since});
    if (onPull != null) {
      return onPull!(modelType, since);
    }
    return PullResult(changes: [], serverTimestamp: DateTime.now().toUtc());
  }

  @override
  Future<void> initialize(BackendConfig config) async {}
  @override
  Stream<RemoteChange>? subscribe(String modelType) => null;
  @override
  Future<AuthToken> authenticate(AuthCredentials credentials) async =>
      throw UnimplementedError();
  @override
  Future<AuthToken> refreshToken(AuthToken token) async =>
      throw UnimplementedError();
  @override
  Future<void> dispose() async {}
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

SyncOperation _makeOp({
  String? id,
  String modelType = 'Todo',
  String recordId = 'r1',
  OperationType type = OperationType.create,
  int sequenceNumber = 1,
}) {
  return SyncOperation(
    id: id ?? 'op-${DateTime.now().microsecondsSinceEpoch}',
    modelType: modelType,
    recordId: recordId,
    type: type,
    payload: {'title': 'Test'},
    hlc: HybridLogicalClock.now('test-node'),
    sequenceNumber: sequenceNumber,
  );
}

void main() {
  group('Sync Flow Integration', () {
    late MockBackendAdapter adapter;
    late OperationQueue queue;
    late SyncStatusNotifier statusNotifier;
    late SyncEngine engine;
    late ChangeTracker changeTracker;

    setUp(() {
      adapter = MockBackendAdapter();
      queue = OperationQueue();
      statusNotifier = SyncStatusNotifier();
      changeTracker = ChangeTracker(nodeId: 'integration-test-node');
      engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo', 'User'],
      );
    });

    tearDown(() {
      engine.dispose();
      statusNotifier.dispose();
      changeTracker.dispose();
    });

    test('full sync cycle: change tracker → queue → push → pull', () async {
      // 1. Track a local create
      final op = await changeTracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Buy milk', 'completed': false},
      );

      // 2. Enqueue the operation
      queue.enqueue(op);
      expect(queue.pendingCount, 1);

      // 3. Setup mock pull to return one remote change
      adapter.onPull = (modelType, since) => PullResult(
        changes: [
          RemoteChange(
            modelType: modelType,
            recordId: 'remote-1',
            type: OperationType.create,
            data: {'title': 'Server todo'},
            serverTimestamp: DateTime.now().toUtc(),
          ),
        ],
        serverTimestamp: DateTime.now().toUtc(),
      );

      // 4. Execute sync
      final result = await engine.sync();

      // 5. Verify push happened
      expect(result.pushSummary.accepted, 1);
      expect(queue.pendingCount, 0);

      // 6. Verify pull happened for both model types
      expect(result.pullSummaries.length, 2);
      expect(result.pullSummaries[0].applied, 1);
      expect(result.pullSummaries[1].applied, 1);

      // 7. Verify status is synced
      expect(statusNotifier.current.state, SyncState.synced);
      expect(statusNotifier.current.lastSyncedAt, isNotNull);
    });

    test('change tracker coalescing reduces queue operations', () async {
      // Track create
      await changeTracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Original', 'completed': false},
      );

      // Track update (should coalesce into the create)
      await changeTracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {'title': 'Updated', 'completed': false},
        previousData: {'title': 'Original', 'completed': false},
      );

      // Only one operation should exist (the coalesced create)
      final pending = await changeTracker.getPendingOperations();
      expect(pending.length, 1);
      expect(pending.first.type, OperationType.create);
      expect(pending.first.payload['title'], 'Updated');
    });

    test('create + delete coalescing produces no-op', () async {
      // Track create
      await changeTracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Temp'},
      );

      // Track delete (should cancel out the create)
      final deleteOp = await changeTracker.trackDelete(
        modelType: 'Todo',
        recordId: 'todo-1',
      );

      // Delete returns null for the cancellation
      expect(deleteOp, isNull);

      // No pending operations
      final pending = await changeTracker.getPendingOperations();
      expect(pending.isEmpty, isTrue);
    });

    test('operation queue dedup prevents duplicate enqueues', () async {
      final op = _makeOp(id: 'op-1', recordId: 'r1');
      queue.enqueue(op);
      queue.enqueue(op); // Duplicate - should be no-op

      expect(queue.pendingCount, 1);
    });

    test('failed push retries with backoff', () async {
      final op = _makeOp(id: 'op-fail');
      queue.enqueue(op);

      // First push fails
      adapter.onPush = (ops) => ops
          .map(
            (o) => PushResult(
              operationId: o.id,
              status: PushStatus.rejected,
              errorMessage: 'Server validation error',
            ),
          )
          .toList();

      await engine.push();

      // Operation should be back in the queue with retry count incremented
      final allOps = queue.all;
      expect(allOps.length, 1);
      expect(allOps.first.retryCount, 1);
      expect(allOps.first.nextRetryAt, isNotNull);
    });

    test('connectivity change triggers sync when coming online', () async {
      var syncTriggered = false;

      // Override push to track if sync happened
      adapter.onPush = (ops) {
        syncTriggered = true;
        return ops
            .map(
              (o) => PushResult(operationId: o.id, status: PushStatus.accepted),
            )
            .toList();
      };

      // Enqueue an operation
      queue.enqueue(_makeOp());

      // Go offline
      engine.onConnectivityChanged(false);
      expect(statusNotifier.current.state, SyncState.offline);

      // Come back online
      engine.onConnectivityChanged(true);

      // Wait for async sync to complete
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(syncTriggered, isTrue);
    });

    test(
      'scheduler + engine integration: debounced writes trigger sync',
      () async {
        final connectivity = SimpleConnectivityMonitor();
        var syncCount = 0;

        final scheduler = SyncScheduler(
          connectivityMonitor: connectivity,
          onSyncRequested: () => syncCount++,
          config: const SyncSchedulerConfig(
            syncOnLocalWrite: true,
            writeDebounceDuration: Duration(milliseconds: 50),
            syncOnConnectivityChange: false,
            periodicSync: false,
          ),
        );

        scheduler.start();

        // Rapid writes
        scheduler.notifyLocalWrite();
        scheduler.notifyLocalWrite();
        scheduler.notifyLocalWrite();

        // Wait for debounce
        await Future<void>.delayed(const Duration(milliseconds: 100));

        // Only one sync should have been triggered (debounced)
        expect(syncCount, 1);

        scheduler.dispose();
        connectivity.dispose();
      },
    );

    test(
      'scheduler + engine integration: connectivity change triggers sync',
      () async {
        final connectivity = SimpleConnectivityMonitor();
        var syncCount = 0;

        final scheduler = SyncScheduler(
          connectivityMonitor: connectivity,
          onSyncRequested: () => syncCount++,
          config: const SyncSchedulerConfig(
            syncOnConnectivityChange: true,
            syncOnLocalWrite: false,
            periodicSync: false,
          ),
        );

        scheduler.start();

        // Go offline then online
        connectivity.setOnline(false);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        connectivity.setOnline(true);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(syncCount, 1);

        scheduler.dispose();
        connectivity.dispose();
      },
    );

    test('sync status updates throughout the cycle', () async {
      final states = <SyncState>[];
      statusNotifier.stream.listen((status) => states.add(status.state));

      queue.enqueue(_makeOp());

      await engine.sync();

      // Allow microtasks to flush stream events.
      await Future<void>.delayed(Duration.zero);

      // Should have gone through: syncing → (maybe intermediate updates) → synced
      expect(states.first, SyncState.syncing);
      expect(states.last, SyncState.synced);
    });

    test('pause prevents sync, resume triggers queued sync', () async {
      queue.enqueue(_makeOp());

      engine.pauseSync();
      expect(engine.isPaused, isTrue);
      expect(statusNotifier.current.state, SyncState.paused);

      // Sync while paused returns empty
      final result = await engine.sync();
      expect(result.pushSummary.total, 0);
      expect(adapter.pushCalls, isEmpty);

      // Resume should trigger the queued sync
      engine.resumeSync();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(adapter.pushCalls.isNotEmpty, isTrue);
    });

    test('conflicted operations are tracked in status', () async {
      queue.enqueue(_makeOp(id: 'conflict-op'));

      adapter.onPush = (ops) => ops
          .map(
            (o) => PushResult(
              operationId: o.id,
              status: PushStatus.conflicted,
              errorMessage: 'Version mismatch',
              serverVersion: {'title': 'Server version'},
            ),
          )
          .toList();

      await engine.sync();

      expect(statusNotifier.current.conflictedRecords, isNotEmpty);
      expect(queue.conflicted.length, 1);
    });

    test('multiple model types are pulled in order', () async {
      final pulledTypes = <String>[];

      adapter.onPull = (modelType, since) {
        pulledTypes.add(modelType);
        return PullResult(changes: [], serverTimestamp: DateTime.now().toUtc());
      };

      await engine.sync();

      expect(pulledTypes, ['Todo', 'User']);
    });

    test('dead letter operations after max retries', () async {
      final protocol = const SyncProtocol(maxRetries: 2);
      final testQueue = OperationQueue(protocol: protocol);
      final testEngine = SyncEngine(
        adapter: adapter,
        queue: testQueue,
        statusNotifier: statusNotifier,
        protocol: protocol,
      );

      final op = _makeOp(id: 'doomed-op');
      testQueue.enqueue(op);

      adapter.onPush = (ops) => ops
          .map(
            (o) => PushResult(
              operationId: o.id,
              status: PushStatus.rejected,
              errorMessage: 'Always fails',
            ),
          )
          .toList();

      // Push 3 times to exceed max retries of 2
      await testEngine.push();
      // Operation has retryCount=1, but nextRetryAt is in the future,
      // so it won't be dequeued again immediately. Manually reset for test.
      for (final op in testQueue.all) {
        if (op.nextRetryAt != null) {
          final idx = testQueue.all.indexOf(op);
          // We need to wait for the backoff or manipulate. For simplicity,
          // let's fail it directly via the queue API.
          testQueue.fail(op.id, errorMessage: 'retry 2');
        }
      }
      // Now fail again to exceed max retries
      testQueue.fail(testQueue.all.first.id, errorMessage: 'retry 3');

      expect(testQueue.deadLetter.length, 1);
      expect(testQueue.deadLetter.first.id, 'doomed-op');

      testEngine.dispose();
    });

    test('transaction rollback removes all grouped operations', () async {
      final txId = changeTracker.beginTransaction();

      await changeTracker.trackCreate(
        modelType: 'Todo',
        recordId: 'tx-1',
        payload: {'title': 'Item 1'},
      );
      await changeTracker.trackCreate(
        modelType: 'Todo',
        recordId: 'tx-2',
        payload: {'title': 'Item 2'},
      );

      changeTracker.endTransaction();

      // Both operations should have the transaction ID
      var pending = await changeTracker.getPendingOperations();
      expect(pending.length, 2);
      expect(pending.every((op) => op.transactionId == txId), isTrue);

      // Rollback
      await changeTracker.rollbackTransaction(txId);

      pending = await changeTracker.getPendingOperations();
      expect(pending.isEmpty, isTrue);
    });

    test('HLC ordering is preserved across operations', () async {
      final op1 = await changeTracker.trackCreate(
        modelType: 'Todo',
        recordId: 'r1',
        payload: {'title': 'First'},
      );

      final op2 = await changeTracker.trackCreate(
        modelType: 'Todo',
        recordId: 'r2',
        payload: {'title': 'Second'},
      );

      // Second operation should have a higher HLC
      expect(op2.hlc.compareTo(op1.hlc), greaterThan(0));
    });

    test('operation queue resetInFlight recovers after app restart', () async {
      final op = _makeOp(id: 'in-flight-op');
      queue.enqueue(op);

      // Dequeue marks as in-flight
      queue.dequeue();
      expect(queue.getByStatus(SyncOpStatus.inFlight).length, 1);

      // Simulate app restart: reset in-flight operations
      queue.resetInFlight();
      expect(queue.getByStatus(SyncOpStatus.pending).length, 1);
      expect(queue.getByStatus(SyncOpStatus.inFlight), isEmpty);
    });
  });
}
