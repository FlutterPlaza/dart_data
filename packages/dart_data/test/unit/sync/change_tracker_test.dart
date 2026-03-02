import 'dart:async';

import 'package:dart_data/src/sync/change_tracker.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

void main() {
  late ChangeTracker tracker;

  /// Helper: create a fresh tracker with a deterministic clock.
  ChangeTracker createTracker({
    String nodeId = 'test-node',
    HybridLogicalClock? clock,
  }) {
    return ChangeTracker(
      nodeId: nodeId,
      initialClock:
          clock ??
          HybridLogicalClock(wallTime: 1000, logicalCounter: 0, nodeId: nodeId),
    );
  }

  setUp(() async {
    tracker = createTracker();
    await tracker.initialize();
  });

  tearDown(() {
    tracker.dispose();
  });

  // ---------------------------------------------------------------------------
  // Tracking Creates
  // ---------------------------------------------------------------------------
  group('Tracking Creates', () {
    test('records a create operation when a new record is saved', () async {
      final op = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Buy milk', 'done': false},
      );

      expect(op.modelType, equals('Todo'));
      expect(op.recordId, equals('todo-1'));
      expect(op.type, equals(OperationType.create));
      expect(op.status, equals(SyncOpStatus.pending));
    });

    test('captures full payload for create operations', () async {
      final payload = {'title': 'Buy milk', 'done': false, 'priority': 1};
      final op = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: payload,
      );

      expect(op.payload, equals(payload));
    });

    test('assigns HLC timestamp to operation', () async {
      final op = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Test'},
      );

      expect(op.hlc, isNotNull);
      expect(op.hlc.nodeId, equals('test-node'));
      // The clock should have been incremented from the initial value.
      expect(
        op.hlc >
            const HybridLogicalClock(
              wallTime: 1000,
              logicalCounter: 0,
              nodeId: 'test-node',
            ),
        isTrue,
      );
    });

    test('tracks multiple creates in order', () async {
      final op1 = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'First'},
      );
      final op2 = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Second'},
      );
      final op3 = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-3',
        payload: {'title': 'Third'},
      );

      expect(op1.hlc < op2.hlc, isTrue);
      expect(op2.hlc < op3.hlc, isTrue);
      expect(op1.sequenceNumber < op2.sequenceNumber, isTrue);
      expect(op2.sequenceNumber < op3.sequenceNumber, isTrue);
    });

    test('increments sequence number', () async {
      final op1 = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'First'},
      );
      final op2 = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Second'},
      );

      expect(op2.sequenceNumber, equals(op1.sequenceNumber + 1));
    });
  });

  // ---------------------------------------------------------------------------
  // Tracking Updates
  // ---------------------------------------------------------------------------
  group('Tracking Updates', () {
    test(
      'records an update operation when existing record is modified',
      () async {
        final op = await tracker.trackUpdate(
          modelType: 'Todo',
          recordId: 'todo-1',
          newData: {'title': 'Updated', 'done': true},
          previousData: {'title': 'Original', 'done': false},
        );

        expect(op, isNotNull);
        expect(op!.modelType, equals('Todo'));
        expect(op.recordId, equals('todo-1'));
        expect(op.type, equals(OperationType.update));
        expect(op.status, equals(SyncOpStatus.pending));
      },
    );

    test('captures only changed fields in the diff', () async {
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {'title': 'Updated', 'done': false, 'priority': 1},
        previousData: {'title': 'Original', 'done': false, 'priority': 1},
      );

      expect(op, isNotNull);
      // Only 'title' changed.
      expect(op!.changedFields, equals({'title'}));
      expect(op.payload, equals({'title': 'Updated'}));
      expect(op.payload.containsKey('done'), isFalse);
      expect(op.payload.containsKey('priority'), isFalse);
    });

    test('detects no-op updates (same values) and skips them', () async {
      final data = {'title': 'Same', 'done': false};
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: Map.from(data),
        previousData: Map.from(data),
      );

      expect(op, isNull);
    });

    test(
      'coalesces multiple updates to same record into one operation',
      () async {
        // First update: change title.
        final op1 = await tracker.trackUpdate(
          modelType: 'Todo',
          recordId: 'todo-1',
          newData: {'title': 'Updated', 'done': false},
          previousData: {'title': 'Original', 'done': false},
        );
        expect(op1, isNotNull);

        // Second update: change done. Should coalesce into the first.
        final op2 = await tracker.trackUpdate(
          modelType: 'Todo',
          recordId: 'todo-1',
          newData: {'title': 'Updated', 'done': true},
          previousData: {'title': 'Updated', 'done': false},
        );
        expect(op2, isNotNull);

        // Should be the same operation (same id), with merged fields.
        expect(op2!.id, equals(op1!.id));
        expect(op2.changedFields, containsAll(['title', 'done']));
        expect(op2.payload['title'], equals('Updated'));
        expect(op2.payload['done'], equals(true));

        // Only one pending operation total.
        final pending = await tracker.getPendingOperations();
        final updates = pending
            .where(
              (op) =>
                  op.recordId == 'todo-1' && op.type == OperationType.update,
            )
            .toList();
        expect(updates, hasLength(1));
      },
    );

    test('preserves field-level change history for merge', () async {
      // First update.
      await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {'title': 'A', 'done': false},
        previousData: {'title': 'B', 'done': false},
      );

      // Second update adds another changed field.
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {'title': 'A', 'done': true, 'priority': 2},
        previousData: {'title': 'A', 'done': false, 'priority': 1},
      );

      expect(op, isNotNull);
      // changedFields should include title (from first), done + priority (from second).
      expect(op!.changedFields, containsAll(['title', 'done', 'priority']));
    });

    test(
      'coalesces update into pending create (updates create payload)',
      () async {
        // Create a record.
        final createOp = await tracker.trackCreate(
          modelType: 'Todo',
          recordId: 'todo-1',
          payload: {'title': 'Original', 'done': false},
        );

        // Now update the same record. The update should merge into the create.
        final updateOp = await tracker.trackUpdate(
          modelType: 'Todo',
          recordId: 'todo-1',
          newData: {'title': 'Modified', 'done': false},
          previousData: {'title': 'Original', 'done': false},
        );

        expect(updateOp, isNotNull);
        // The update should have been merged into the create operation.
        expect(updateOp!.id, equals(createOp.id));
        expect(updateOp.type, equals(OperationType.create));
        expect(updateOp.payload['title'], equals('Modified'));
        expect(updateOp.payload['done'], equals(false));

        // There should be exactly one pending operation (the updated create).
        final pending = await tracker.getPendingOperations();
        expect(pending, hasLength(1));
        expect(pending.first.type, equals(OperationType.create));
      },
    );
  });

  // ---------------------------------------------------------------------------
  // Tracking Deletes
  // ---------------------------------------------------------------------------
  group('Tracking Deletes', () {
    test('records a delete operation with the record ID', () async {
      final op = await tracker.trackDelete(
        modelType: 'Todo',
        recordId: 'todo-1',
      );

      expect(op, isNotNull);
      expect(op!.modelType, equals('Todo'));
      expect(op.recordId, equals('todo-1'));
      expect(op.type, equals(OperationType.delete));
      expect(op.status, equals(SyncOpStatus.pending));
    });

    test('coalesces create+delete into no-op (record never synced)', () async {
      // Create a record locally.
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Ephemeral'},
      );

      // Delete it before sync. Should return null (no-op).
      final deleteOp = await tracker.trackDelete(
        modelType: 'Todo',
        recordId: 'todo-1',
      );

      expect(deleteOp, isNull);

      // No pending operations should remain.
      final pending = await tracker.getPendingOperations();
      expect(pending, isEmpty);
    });

    test(
      'coalesces update+delete into just delete (removes pending update)',
      () async {
        // Track an update.
        await tracker.trackUpdate(
          modelType: 'Todo',
          recordId: 'todo-1',
          newData: {'title': 'Changed'},
          previousData: {'title': 'Original'},
        );
        expect((await tracker.getPendingOperations()), hasLength(1));

        // Delete the same record. The pending update should be removed.
        final deleteOp = await tracker.trackDelete(
          modelType: 'Todo',
          recordId: 'todo-1',
        );

        expect(deleteOp, isNotNull);
        expect(deleteOp!.type, equals(OperationType.delete));

        // Only the delete should remain.
        final pending = await tracker.getPendingOperations();
        expect(pending, hasLength(1));
        expect(pending.first.type, equals(OperationType.delete));
      },
    );
  });

  // ---------------------------------------------------------------------------
  // Tracking Batch/Transactions
  // ---------------------------------------------------------------------------
  group('Tracking Batch/Transactions', () {
    test('beginTransaction returns transaction ID', () {
      final txId = tracker.beginTransaction();

      expect(txId, isNotNull);
      expect(txId, isNotEmpty);
    });

    test('all operations in transaction share same transaction ID', () async {
      final txId = tracker.beginTransaction();

      final op1 = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'First'},
      );
      final op2 = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Second'},
      );

      tracker.endTransaction();

      expect(op1.transactionId, equals(txId));
      expect(op2.transactionId, equals(txId));
    });

    test('endTransaction clears current transaction', () async {
      tracker.beginTransaction();
      tracker.endTransaction();

      final op = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'After tx'},
      );

      expect(op.transactionId, isNull);
    });

    test('rollbackTransaction removes all operations with that ID', () async {
      final txId = tracker.beginTransaction();

      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'First'},
      );
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Second'},
      );

      tracker.endTransaction();

      // Create an operation outside the transaction.
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-3',
        payload: {'title': 'Outside'},
      );

      expect((await tracker.getPendingOperations()), hasLength(3));

      // Rollback the transaction.
      await tracker.rollbackTransaction(txId);

      final pending = await tracker.getPendingOperations();
      expect(pending, hasLength(1));
      expect(pending.first.recordId, equals('todo-3'));
    });
  });

  // ---------------------------------------------------------------------------
  // Operation Stream
  // ---------------------------------------------------------------------------
  group('Operation Stream', () {
    test('emits operations on trackCreate', () async {
      final ops = <SyncOperation>[];
      final sub = tracker.onOperation.listen(ops.add);

      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Test'},
      );

      // Allow the stream event to propagate.
      await Future<void>.delayed(Duration.zero);

      expect(ops, hasLength(1));
      expect(ops.first.type, equals(OperationType.create));

      await sub.cancel();
    });

    test('emits operations on trackUpdate', () async {
      final ops = <SyncOperation>[];
      final sub = tracker.onOperation.listen(ops.add);

      await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {'title': 'New'},
        previousData: {'title': 'Old'},
      );

      await Future<void>.delayed(Duration.zero);

      expect(ops, hasLength(1));
      expect(ops.first.type, equals(OperationType.update));

      await sub.cancel();
    });

    test('emits operations on trackDelete', () async {
      final ops = <SyncOperation>[];
      final sub = tracker.onOperation.listen(ops.add);

      await tracker.trackDelete(modelType: 'Todo', recordId: 'todo-1');

      await Future<void>.delayed(Duration.zero);

      expect(ops, hasLength(1));
      expect(ops.first.type, equals(OperationType.delete));

      await sub.cancel();
    });

    test('does not emit for no-op updates', () async {
      final ops = <SyncOperation>[];
      final sub = tracker.onOperation.listen(ops.add);

      final data = {'title': 'Same', 'done': false};
      await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: Map.from(data),
        previousData: Map.from(data),
      );

      await Future<void>.delayed(Duration.zero);

      expect(ops, isEmpty);

      await sub.cancel();
    });
  });

  // ---------------------------------------------------------------------------
  // Clock Management
  // ---------------------------------------------------------------------------
  group('Clock Management', () {
    test('HLC increments on each tracked operation', () async {
      final initialClock = tracker.clock;

      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'First'},
      );
      final clockAfterFirst = tracker.clock;
      expect(clockAfterFirst > initialClock, isTrue);

      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Second'},
      );
      final clockAfterSecond = tracker.clock;
      expect(clockAfterSecond > clockAfterFirst, isTrue);
    });

    test('mergeRemoteClock updates local clock', () {
      final initialClock = tracker.clock;

      const remoteClock = HybridLogicalClock(
        wallTime: 999999,
        logicalCounter: 50,
        nodeId: 'remote-node',
      );

      tracker.mergeRemoteClock(remoteClock);

      // The local clock should now be ahead of both the initial and remote.
      expect(tracker.clock > initialClock, isTrue);
      expect(tracker.clock > remoteClock, isTrue);
      // The node ID should still be the local one.
      expect(tracker.clock.nodeId, equals('test-node'));
    });
  });

  // ---------------------------------------------------------------------------
  // Enable/Disable
  // ---------------------------------------------------------------------------
  group('Enable/Disable', () {
    test(
      'setTrackingEnabled(false) still returns operation but does not persist',
      () async {
        tracker.setTrackingEnabled(false);

        final op = await tracker.trackCreate(
          modelType: 'Todo',
          recordId: 'todo-1',
          payload: {'title': 'Not tracked'},
        );

        // Operation is returned.
        expect(op, isNotNull);
        expect(op.modelType, equals('Todo'));

        // But nothing is persisted.
        final pending = await tracker.getPendingOperations();
        expect(pending, isEmpty);
      },
    );

    test('setTrackingEnabled(true) resumes persistence', () async {
      tracker.setTrackingEnabled(false);
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Skipped'},
      );

      tracker.setTrackingEnabled(true);
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Tracked'},
      );

      final pending = await tracker.getPendingOperations();
      expect(pending, hasLength(1));
      expect(pending.first.recordId, equals('todo-2'));
    });

    test('setTrackingEnabled(false) does not emit on stream', () async {
      final ops = <SyncOperation>[];
      final sub = tracker.onOperation.listen(ops.add);

      tracker.setTrackingEnabled(false);
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Silent'},
      );

      await Future<void>.delayed(Duration.zero);

      expect(ops, isEmpty);

      await sub.cancel();
    });

    test('isTrackingEnabled reflects current state', () {
      expect(tracker.isTrackingEnabled, isTrue);
      tracker.setTrackingEnabled(false);
      expect(tracker.isTrackingEnabled, isFalse);
      tracker.setTrackingEnabled(true);
      expect(tracker.isTrackingEnabled, isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // Pending Operations
  // ---------------------------------------------------------------------------
  group('Pending Operations', () {
    test('getPendingOperations returns all pending ops', () async {
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'First'},
      );
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Second'},
      );
      await tracker.trackDelete(modelType: 'Todo', recordId: 'todo-3');

      final pending = await tracker.getPendingOperations();
      expect(pending, hasLength(3));
    });

    test('getPendingCount returns correct count', () async {
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'First'},
      );
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Second'},
      );

      final count = await tracker.getPendingCount();
      expect(count, equals(2));
    });

    test('operations are ordered by sequence number', () async {
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-3',
        payload: {'title': 'Third'},
      );
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'First'},
      );
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-2',
        payload: {'title': 'Second'},
      );

      final pending = await tracker.getPendingOperations();
      expect(pending, hasLength(3));
      // They should be sorted by sequence number (ascending).
      expect(pending[0].sequenceNumber < pending[1].sequenceNumber, isTrue);
      expect(pending[1].sequenceNumber < pending[2].sequenceNumber, isTrue);
      // Verify the order matches creation order.
      expect(pending[0].recordId, equals('todo-3'));
      expect(pending[1].recordId, equals('todo-1'));
      expect(pending[2].recordId, equals('todo-2'));
    });
  });

  // ---------------------------------------------------------------------------
  // Edge Cases
  // ---------------------------------------------------------------------------
  group('Edge Cases', () {
    test('handles null fields in payload', () async {
      final op = await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Test', 'description': null},
      );

      expect(op.payload['description'], isNull);
      expect(op.changedFields, contains('description'));
    });

    test('handles empty changed fields', () async {
      // An update where all fields match = no-op.
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: <String, dynamic>{},
        previousData: <String, dynamic>{},
      );

      expect(op, isNull);
    });

    test('concurrent creates for different records', () async {
      // Run creates in parallel (Futures complete in arbitrary order).
      final results = await Future.wait([
        tracker.trackCreate(
          modelType: 'Todo',
          recordId: 'todo-1',
          payload: {'title': 'One'},
        ),
        tracker.trackCreate(
          modelType: 'Todo',
          recordId: 'todo-2',
          payload: {'title': 'Two'},
        ),
        tracker.trackCreate(
          modelType: 'Todo',
          recordId: 'todo-3',
          payload: {'title': 'Three'},
        ),
      ]);

      // All three should succeed with unique IDs and sequence numbers.
      final ids = results.map((op) => op.id).toSet();
      expect(ids, hasLength(3));

      final seqs = results.map((op) => op.sequenceNumber).toSet();
      expect(seqs, hasLength(3));

      final pending = await tracker.getPendingOperations();
      expect(pending, hasLength(3));
    });

    test('skips metadata fields (prefixed with _) in update diff', () async {
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {'title': 'New', '_version': 2, '_syncedAt': 12345},
        previousData: {'title': 'Old', '_version': 1, '_syncedAt': 0},
      );

      expect(op, isNotNull);
      // Only 'title' should appear (metadata fields are skipped).
      expect(op!.changedFields, equals({'title'}));
      expect(op.payload, equals({'title': 'New'}));
    });

    test('deep equality check for nested maps in payload', () async {
      final nested = {
        'tags': {'a': 1, 'b': 2},
      };
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {'data': Map<String, dynamic>.from(nested)},
        previousData: {'data': Map<String, dynamic>.from(nested)},
      );

      // Deep equality should detect no change.
      expect(op, isNull);
    });

    test('deep equality check for nested lists in payload', () async {
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {
          'tags': ['a', 'b', 'c'],
        },
        previousData: {
          'tags': ['a', 'b', 'c'],
        },
      );

      expect(op, isNull);
    });

    test('detects change in nested map', () async {
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {
          'meta': {'color': 'blue'},
        },
        previousData: {
          'meta': {'color': 'red'},
        },
      );

      expect(op, isNotNull);
      expect(op!.changedFields, equals({'meta'}));
    });

    test('detects change in nested list', () async {
      final op = await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {
          'tags': ['a', 'b', 'd'],
        },
        previousData: {
          'tags': ['a', 'b', 'c'],
        },
      );

      expect(op, isNotNull);
      expect(op!.changedFields, equals({'tags'}));
    });

    test('create + update + delete coalesces to no-op', () async {
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Temp'},
      );
      await tracker.trackUpdate(
        modelType: 'Todo',
        recordId: 'todo-1',
        newData: {'title': 'Modified'},
        previousData: {'title': 'Temp'},
      );
      // Delete should cancel the entire chain.
      final deleteOp = await tracker.trackDelete(
        modelType: 'Todo',
        recordId: 'todo-1',
      );

      expect(deleteOp, isNull);
      final pending = await tracker.getPendingOperations();
      expect(pending, isEmpty);
    });

    test('hard delete flag is captured in payload', () async {
      final op = await tracker.trackDelete(
        modelType: 'Todo',
        recordId: 'todo-1',
        hard: true,
      );

      expect(op, isNotNull);
      expect(op!.payload['hard'], isTrue);
    });

    test('soft delete flag is captured in payload', () async {
      final op = await tracker.trackDelete(
        modelType: 'Todo',
        recordId: 'todo-1',
        hard: false,
      );

      expect(op, isNotNull);
      expect(op!.payload['hard'], isFalse);
    });

    test('allOperations returns unmodifiable list', () async {
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Test'},
      );

      final ops = tracker.allOperations;
      expect(ops, hasLength(1));

      // Attempting to modify should throw.
      expect(() => ops.removeAt(0), throwsUnsupportedError);
    });

    test('dispose closes operation stream', () async {
      tracker.dispose();

      // After dispose, the stream should be done.
      final isDone = Completer<bool>();
      tracker.onOperation.listen((_) {}, onDone: () => isDone.complete(true));

      expect(await isDone.future, isTrue);

      // Create a new tracker for tearDown to dispose safely.
      tracker = createTracker();
    });
  });

  // ---------------------------------------------------------------------------
  // Multiple model types
  // ---------------------------------------------------------------------------
  group('Multiple Model Types', () {
    test('tracks operations for different model types independently', () async {
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'todo-1',
        payload: {'title': 'Todo item'},
      );
      await tracker.trackCreate(
        modelType: 'User',
        recordId: 'user-1',
        payload: {'name': 'Alice'},
      );

      final pending = await tracker.getPendingOperations();
      expect(pending, hasLength(2));
      expect(
        pending.map((op) => op.modelType).toSet(),
        equals({'Todo', 'User'}),
      );
    });

    test('coalescing only applies within same model type and record', () async {
      // Create for Todo.
      await tracker.trackCreate(
        modelType: 'Todo',
        recordId: 'shared-id',
        payload: {'title': 'Todo'},
      );

      // Delete for User with same record ID should NOT cancel the Todo create.
      final deleteOp = await tracker.trackDelete(
        modelType: 'User',
        recordId: 'shared-id',
      );

      expect(deleteOp, isNotNull);
      final pending = await tracker.getPendingOperations();
      // Both should be present: the Todo create and the User delete.
      expect(pending, hasLength(2));
    });
  });
}
