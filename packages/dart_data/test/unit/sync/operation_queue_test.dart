import 'package:dart_data/src/backend/sync_protocol.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/operation_queue.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

/// Helper to create a [SyncOperation] with sensible defaults.
SyncOperation _makeOp({
  String? id,
  String modelType = 'User',
  String recordId = 'user-1',
  OperationType type = OperationType.create,
  Map<String, dynamic> payload = const {},
  SyncOpStatus status = SyncOpStatus.pending,
  int sequenceNumber = 0,
  int retryCount = 0,
  DateTime? nextRetryAt,
  String? errorMessage,
}) {
  return SyncOperation(
    id: id,
    modelType: modelType,
    recordId: recordId,
    type: type,
    payload: payload,
    hlc: HybridLogicalClock.zero('test-node'),
    status: status,
    sequenceNumber: sequenceNumber,
    retryCount: retryCount,
    nextRetryAt: nextRetryAt,
    errorMessage: errorMessage,
  );
}

void main() {
  // Use a protocol with small values for easier testing.
  late SyncProtocol protocol;
  late OperationQueue queue;

  setUp(() {
    protocol = const SyncProtocol(
      maxBatchSize: 3,
      maxRetries: 3,
      initialRetryDelay: Duration(seconds: 1),
      retryBackoffMultiplier: 2.0,
      maxRetryDelay: Duration(minutes: 5),
    );
    queue = OperationQueue(protocol: protocol);
  });

  // ---------------------------------------------------------------------------
  // Enqueue
  // ---------------------------------------------------------------------------
  group('Enqueue', () {
    test('adds operation to queue', () {
      final op = _makeOp(id: 'op-1');
      final result = queue.enqueue(op);

      expect(result, isTrue);
      expect(queue.length, 1);
      expect(queue.all.first.id, 'op-1');
    });

    test('maintains FIFO order', () {
      final op1 = _makeOp(id: 'op-1', sequenceNumber: 1);
      final op2 = _makeOp(id: 'op-2', recordId: 'user-2', sequenceNumber: 2);
      final op3 = _makeOp(id: 'op-3', recordId: 'user-3', sequenceNumber: 3);

      queue.enqueue(op1);
      queue.enqueue(op2);
      queue.enqueue(op3);

      expect(
        queue.all.map((o) => o.id).toList(),
        equals(['op-1', 'op-2', 'op-3']),
      );
    });

    test('assigns incrementing sequence numbers (done by caller)', () {
      // Sequence numbers are set by the caller, not by the queue.
      final op1 = _makeOp(id: 'op-1', sequenceNumber: 10);
      final op2 = _makeOp(id: 'op-2', recordId: 'user-2', sequenceNumber: 20);
      queue.enqueue(op1);
      queue.enqueue(op2);

      expect(queue.all[0].sequenceNumber, 10);
      expect(queue.all[1].sequenceNumber, 20);
    });

    test(
      'deduplicates identical operations (same model+record+type+pending)',
      () {
        final op1 = _makeOp(id: 'op-1');
        final op2 = _makeOp(id: 'op-2'); // same model, record, type

        queue.enqueue(op1);
        final result = queue.enqueue(op2);

        expect(result, isTrue);
        expect(queue.length, 1);
        expect(queue.all.first.id, 'op-1'); // original kept
      },
    );

    test('does not deduplicate operations with different types', () {
      final opCreate = _makeOp(id: 'op-1', type: OperationType.create);
      final opUpdate = _makeOp(id: 'op-2', type: OperationType.update);

      queue.enqueue(opCreate);
      queue.enqueue(opUpdate);

      expect(queue.length, 2);
    });

    test('does not deduplicate operations for different records', () {
      final op1 = _makeOp(id: 'op-1', recordId: 'user-1');
      final op2 = _makeOp(id: 'op-2', recordId: 'user-2');

      queue.enqueue(op1);
      queue.enqueue(op2);

      expect(queue.length, 2);
    });

    test('does not deduplicate when existing is not pending', () {
      final op1 = _makeOp(id: 'op-1', status: SyncOpStatus.inFlight);
      // Manually add in-flight op (bypasses dedup since it's not pending).
      queue.enqueue(op1);
      // Same model+record+type but the existing one is in-flight, not pending.
      final op2 = _makeOp(id: 'op-2');
      queue.enqueue(op2);

      // op1 was not pending so it was added; op2 also gets added since dedup
      // only looks at pending ops. But op1 wasn't pending so it was added via
      // the normal path. Actually: enqueue adds regardless of status for op1;
      // dedup checks for existing pending only.
      // op1 status is inFlight, so dedup won't find it as pending -> op2 added.
      expect(queue.length, 2);
    });

    test('returns false when queue is at capacity', () {
      final smallQueue = OperationQueue(protocol: protocol, maxQueueSize: 2);
      smallQueue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      smallQueue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2'));

      final result = smallQueue.enqueue(_makeOp(id: 'op-3', recordId: 'r-3'));

      expect(result, isFalse);
      expect(smallQueue.length, 2);
    });
  });

  // ---------------------------------------------------------------------------
  // Dequeue
  // ---------------------------------------------------------------------------
  group('Dequeue', () {
    test('returns oldest pending operations first', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1', sequenceNumber: 1));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2', sequenceNumber: 2));
      queue.enqueue(_makeOp(id: 'op-3', recordId: 'r-3', sequenceNumber: 3));

      final batch = queue.dequeue(batchSize: 2);

      expect(batch.length, 2);
      expect(batch[0].id, 'op-1');
      expect(batch[1].id, 'op-2');
    });

    test('respects batch size limit', () {
      for (var i = 0; i < 10; i++) {
        queue.enqueue(
          _makeOp(id: 'op-$i', recordId: 'r-$i', sequenceNumber: i),
        );
      }

      // Protocol maxBatchSize is 3.
      final batch = queue.dequeue();

      expect(batch.length, 3);
    });

    test('marks dequeued operations as in-flight', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      queue.dequeue();

      final inQueue = queue.all.first;
      expect(inQueue.status, SyncOpStatus.inFlight);
    });

    test('does not return in-flight operations', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1', sequenceNumber: 1));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2', sequenceNumber: 2));

      // First dequeue picks up op-1.
      queue.dequeue(batchSize: 1);

      // Second dequeue should skip op-1 (now in-flight) and return op-2.
      final batch = queue.dequeue(batchSize: 1);
      expect(batch.length, 1);
      expect(batch.first.id, 'op-2');
    });

    test('returns empty list when queue is empty', () {
      final batch = queue.dequeue();
      expect(batch, isEmpty);
    });

    test('does not return operations waiting for retry backoff', () {
      final futureRetry = DateTime.now().toUtc().add(const Duration(hours: 1));
      queue.enqueue(
        _makeOp(id: 'op-1', recordId: 'r-1', nextRetryAt: futureRetry),
      );

      final batch = queue.dequeue();
      expect(batch, isEmpty);
    });

    test('returns operations whose retry time has passed', () {
      final pastRetry = DateTime.now().toUtc().subtract(
        const Duration(hours: 1),
      );
      queue.enqueue(
        _makeOp(id: 'op-1', recordId: 'r-1', nextRetryAt: pastRetry),
      );

      final batch = queue.dequeue();
      expect(batch.length, 1);
      expect(batch.first.id, 'op-1');
    });
  });

  // ---------------------------------------------------------------------------
  // Complete
  // ---------------------------------------------------------------------------
  group('Complete', () {
    test('removes operation from queue on success', () {
      queue.enqueue(_makeOp(id: 'op-1'));
      expect(queue.length, 1);

      queue.complete('op-1');
      expect(queue.length, 0);
      expect(queue.isEmpty, isTrue);
    });

    test('no-op for unknown operation id', () {
      queue.enqueue(_makeOp(id: 'op-1'));
      queue.complete('nonexistent');
      expect(queue.length, 1);
    });
  });

  // ---------------------------------------------------------------------------
  // Retry
  // ---------------------------------------------------------------------------
  group('Retry', () {
    test('increments retry count on fail', () {
      queue.enqueue(_makeOp(id: 'op-1'));
      queue.dequeue(); // marks in-flight
      queue.fail('op-1');

      final op = queue.all.first;
      expect(op.retryCount, 1);
    });

    test('returns failed operation to pending', () {
      queue.enqueue(_makeOp(id: 'op-1'));
      queue.dequeue(); // in-flight
      queue.fail('op-1');

      final op = queue.all.first;
      expect(op.status, SyncOpStatus.pending);
    });

    test('sets nextRetryAt for backoff', () {
      queue.enqueue(_makeOp(id: 'op-1'));
      queue.dequeue();

      final before = DateTime.now().toUtc();
      queue.fail('op-1');
      final op = queue.all.first;

      expect(op.nextRetryAt, isNotNull);
      // nextRetryAt should be in the future (at least initialRetryDelay * backoff away).
      expect(op.nextRetryAt!.isAfter(before), isTrue);
    });

    test('moves to dead-letter after max retries exceeded', () {
      // maxRetries = 3, so after 4th fail (retryCount goes to 4) it becomes dead-letter.
      queue.enqueue(_makeOp(id: 'op-1', retryCount: 3));
      // retryCount is already at 3; next fail will set it to 4 which is > maxRetries(3).
      queue.fail('op-1');

      final op = queue.all.first;
      expect(op.status, SyncOpStatus.deadLetter);
      expect(op.retryCount, 4);
    });

    test('preserves error message on fail', () {
      queue.enqueue(_makeOp(id: 'op-1'));
      queue.fail('op-1', errorMessage: 'timeout');

      final op = queue.all.first;
      expect(op.errorMessage, 'timeout');
    });

    test('dead-letter operations are queryable', () {
      queue.enqueue(_makeOp(id: 'op-1', retryCount: 3));
      queue.fail('op-1', errorMessage: 'permanent failure');

      expect(queue.deadLetter.length, 1);
      expect(queue.deadLetter.first.id, 'op-1');
      expect(queue.deadLetter.first.errorMessage, 'permanent failure');
    });
  });

  // ---------------------------------------------------------------------------
  // Conflicted
  // ---------------------------------------------------------------------------
  group('Conflicted', () {
    test('marks operation as conflicted', () {
      queue.enqueue(_makeOp(id: 'op-1'));
      queue.markConflicted('op-1', errorMessage: 'version mismatch');

      final op = queue.all.first;
      expect(op.status, SyncOpStatus.conflicted);
      expect(op.errorMessage, 'version mismatch');
    });

    test('conflicted operations are queryable', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2'));
      queue.markConflicted('op-1');

      expect(queue.conflicted.length, 1);
      expect(queue.conflicted.first.id, 'op-1');
    });

    test('no-op for unknown operation id', () {
      queue.enqueue(_makeOp(id: 'op-1'));
      queue.markConflicted('nonexistent');

      expect(queue.all.first.status, SyncOpStatus.pending);
    });
  });

  // ---------------------------------------------------------------------------
  // Priority
  // ---------------------------------------------------------------------------
  group('Priority', () {
    test('delete operations dequeued before creates for same record', () {
      queue.enqueue(
        _makeOp(
          id: 'create-op',
          recordId: 'r-1',
          type: OperationType.create,
          sequenceNumber: 1,
        ),
      );
      queue.enqueue(
        _makeOp(
          id: 'delete-op',
          recordId: 'r-1',
          type: OperationType.delete,
          sequenceNumber: 2,
        ),
      );

      final batch = queue.dequeue();

      expect(batch[0].id, 'delete-op');
      expect(batch[1].id, 'create-op');
    });

    test('delete before update before create for same record', () {
      queue.enqueue(
        _makeOp(
          id: 'create-op',
          recordId: 'r-1',
          type: OperationType.create,
          sequenceNumber: 1,
        ),
      );
      queue.enqueue(
        _makeOp(
          id: 'update-op',
          recordId: 'r-1',
          type: OperationType.update,
          sequenceNumber: 2,
        ),
      );
      queue.enqueue(
        _makeOp(
          id: 'delete-op',
          recordId: 'r-1',
          type: OperationType.delete,
          sequenceNumber: 3,
        ),
      );

      final batch = queue.dequeue();

      expect(
        batch.map((o) => o.id).toList(),
        equals(['delete-op', 'update-op', 'create-op']),
      );
    });

    test('operations for different records maintain sequence order', () {
      queue.enqueue(_makeOp(id: 'op-3', recordId: 'r-3', sequenceNumber: 3));
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1', sequenceNumber: 1));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2', sequenceNumber: 2));

      final batch = queue.dequeue();

      expect(batch.map((o) => o.id).toList(), equals(['op-1', 'op-2', 'op-3']));
    });
  });

  // ---------------------------------------------------------------------------
  // ResetInFlight
  // ---------------------------------------------------------------------------
  group('ResetInFlight', () {
    test('resets in-flight operations to pending', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1', sequenceNumber: 1));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2', sequenceNumber: 2));
      queue.dequeue(); // marks both as in-flight

      expect(queue.getByStatus(SyncOpStatus.inFlight).length, 2);

      queue.resetInFlight();

      expect(queue.getByStatus(SyncOpStatus.inFlight).length, 0);
      expect(queue.getByStatus(SyncOpStatus.pending).length, 2);
    });

    test('does not affect non-in-flight operations', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2'));
      queue.markConflicted('op-2');

      queue.resetInFlight();

      expect(
        queue.all.where((o) => o.id == 'op-1').first.status,
        SyncOpStatus.pending,
      );
      expect(
        queue.all.where((o) => o.id == 'op-2').first.status,
        SyncOpStatus.conflicted,
      );
    });
  });

  // ---------------------------------------------------------------------------
  // Removal
  // ---------------------------------------------------------------------------
  group('Removal', () {
    test('remove by operation ID', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2'));
      queue.remove('op-1');

      expect(queue.length, 1);
      expect(queue.all.first.id, 'op-2');
    });

    test('removeForRecord removes all ops for a record', () {
      queue.enqueue(
        _makeOp(
          id: 'op-1',
          modelType: 'User',
          recordId: 'r-1',
          type: OperationType.create,
        ),
      );
      queue.enqueue(
        _makeOp(
          id: 'op-2',
          modelType: 'User',
          recordId: 'r-1',
          type: OperationType.update,
        ),
      );
      queue.enqueue(_makeOp(id: 'op-3', modelType: 'User', recordId: 'r-2'));

      queue.removeForRecord('User', 'r-1');

      expect(queue.length, 1);
      expect(queue.all.first.id, 'op-3');
    });

    test('removeForRecord only removes matching model type', () {
      queue.enqueue(_makeOp(id: 'op-1', modelType: 'User', recordId: 'r-1'));
      queue.enqueue(_makeOp(id: 'op-2', modelType: 'Task', recordId: 'r-1'));

      queue.removeForRecord('User', 'r-1');

      expect(queue.length, 1);
      expect(queue.all.first.id, 'op-2');
    });

    test('clear empties queue', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2'));
      queue.enqueue(_makeOp(id: 'op-3', recordId: 'r-3'));

      queue.clear();

      expect(queue.length, 0);
      expect(queue.isEmpty, isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // Queue Size
  // ---------------------------------------------------------------------------
  group('Queue Size', () {
    test('reports correct length', () {
      expect(queue.length, 0);

      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      expect(queue.length, 1);

      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2'));
      expect(queue.length, 2);
    });

    test('reports correct pendingCount', () {
      queue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1', sequenceNumber: 1));
      queue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2', sequenceNumber: 2));
      queue.enqueue(_makeOp(id: 'op-3', recordId: 'r-3', sequenceNumber: 3));

      // Dequeue one to in-flight.
      queue.dequeue(batchSize: 1);

      expect(queue.pendingCount, 2);
      expect(queue.length, 3); // total still 3
    });

    test('isEmpty/isNotEmpty work', () {
      expect(queue.isEmpty, isTrue);
      expect(queue.isNotEmpty, isFalse);

      queue.enqueue(_makeOp(id: 'op-1'));
      expect(queue.isEmpty, isFalse);
      expect(queue.isNotEmpty, isTrue);

      queue.clear();
      expect(queue.isEmpty, isTrue);
      expect(queue.isNotEmpty, isFalse);
    });

    test('queue size is bounded (configurable max)', () {
      final smallQueue = OperationQueue(protocol: protocol, maxQueueSize: 3);

      expect(smallQueue.maxQueueSize, 3);

      smallQueue.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      smallQueue.enqueue(_makeOp(id: 'op-2', recordId: 'r-2'));
      smallQueue.enqueue(_makeOp(id: 'op-3', recordId: 'r-3'));

      final result = smallQueue.enqueue(_makeOp(id: 'op-4', recordId: 'r-4'));
      expect(result, isFalse);
      expect(smallQueue.length, 3);
    });

    test('maxQueueSize can be changed at runtime', () {
      final q = OperationQueue(protocol: protocol, maxQueueSize: 1);
      q.enqueue(_makeOp(id: 'op-1', recordId: 'r-1'));
      expect(q.enqueue(_makeOp(id: 'op-2', recordId: 'r-2')), isFalse);

      q.maxQueueSize = 5;
      expect(q.enqueue(_makeOp(id: 'op-2', recordId: 'r-2')), isTrue);
      expect(q.length, 2);
    });
  });

  // ---------------------------------------------------------------------------
  // enqueueAll
  // ---------------------------------------------------------------------------
  group('enqueueAll', () {
    test('adds multiple operations', () {
      queue.enqueueAll([
        _makeOp(id: 'op-1', recordId: 'r-1'),
        _makeOp(id: 'op-2', recordId: 'r-2'),
        _makeOp(id: 'op-3', recordId: 'r-3'),
      ]);

      expect(queue.length, 3);
    });

    test('respects capacity and dedup', () {
      final smallQueue = OperationQueue(protocol: protocol, maxQueueSize: 2);
      smallQueue.enqueueAll([
        _makeOp(id: 'op-1', recordId: 'r-1'),
        _makeOp(id: 'op-2', recordId: 'r-2'),
        _makeOp(id: 'op-3', recordId: 'r-3'), // will be rejected
      ]);

      expect(smallQueue.length, 2);
    });
  });

  // ---------------------------------------------------------------------------
  // Default protocol
  // ---------------------------------------------------------------------------
  group('Default protocol', () {
    test('uses default SyncProtocol when none provided', () {
      final defaultQueue = OperationQueue();
      // Default maxBatchSize is 50.
      for (var i = 0; i < 60; i++) {
        defaultQueue.enqueue(
          _makeOp(id: 'op-$i', recordId: 'r-$i', sequenceNumber: i),
        );
      }

      final batch = defaultQueue.dequeue();
      expect(batch.length, 50);
    });
  });
}
