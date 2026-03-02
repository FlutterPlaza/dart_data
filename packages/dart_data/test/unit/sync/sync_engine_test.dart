import 'dart:async';

import 'package:dart_data/src/backend/backend_adapter.dart';
import 'package:dart_data/src/backend/sync_protocol.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/operation_queue.dart';
import 'package:dart_data/src/sync/sync_engine.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:dart_data/src/sync/sync_status.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Mock BackendAdapter
// ---------------------------------------------------------------------------

/// A configurable mock [BackendAdapter] for testing.
///
/// Push and pull behaviour can be customised per test via the callback fields.
class MockBackendAdapter implements BackendAdapter {
  /// Called when [push] is invoked. Must be set before pushing.
  Future<List<PushResult>> Function(List<SyncOperation> operations)? onPush;

  /// Called when [pull] is invoked. Must be set before pulling.
  Future<PullResult> Function({
    required String modelType,
    required DateTime since,
    int? limit,
  })?
  onPull;

  /// Tracks push calls for assertions.
  final List<List<SyncOperation>> pushCalls = [];

  /// Tracks pull calls for assertions.
  // ignore: library_private_types_in_public_api
  final List<_PullCall> pullCalls = [];

  @override
  Future<void> initialize(BackendConfig config) async {}

  @override
  Future<List<PushResult>> push(List<SyncOperation> operations) async {
    pushCalls.add(operations);
    if (onPush != null) return onPush!(operations);
    // Default: accept everything.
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
    pullCalls.add(_PullCall(modelType: modelType, since: since, limit: limit));
    if (onPull != null) {
      return onPull!(modelType: modelType, since: since, limit: limit);
    }
    // Default: nothing new.
    return PullResult(changes: [], serverTimestamp: DateTime.now().toUtc());
  }

  @override
  Stream<RemoteChange>? subscribe(String modelType) => null;

  @override
  Future<AuthToken> authenticate(AuthCredentials credentials) async {
    return const AuthToken(accessToken: 'mock-token');
  }

  @override
  Future<AuthToken> refreshToken(AuthToken token) async {
    return const AuthToken(accessToken: 'mock-refreshed-token');
  }

  @override
  Future<void> dispose() async {}
}

class _PullCall {
  final String modelType;
  final DateTime since;
  final int? limit;
  _PullCall({required this.modelType, required this.since, this.limit});
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Creates a minimal [SyncOperation] for testing.
SyncOperation _makeOp({
  String? id,
  String modelType = 'Todo',
  String recordId = 'r1',
  OperationType type = OperationType.create,
  Map<String, dynamic>? payload,
  int sequenceNumber = 0,
}) {
  return SyncOperation(
    id: id,
    modelType: modelType,
    recordId: recordId,
    type: type,
    payload: payload ?? {'title': 'Test'},
    hlc: HybridLogicalClock.now('test-node'),
    sequenceNumber: sequenceNumber,
  );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late MockBackendAdapter adapter;
  late OperationQueue queue;
  late SyncStatusNotifier statusNotifier;
  late SyncEngine engine;

  setUp(() {
    adapter = MockBackendAdapter();
    queue = OperationQueue(protocol: const SyncProtocol(maxBatchSize: 50));
    statusNotifier = SyncStatusNotifier();
    engine = SyncEngine(
      adapter: adapter,
      queue: queue,
      statusNotifier: statusNotifier,
      protocol: const SyncProtocol(maxBatchSize: 50),
      modelTypes: ['Todo'],
    );
  });

  tearDown(() {
    engine.dispose();
    statusNotifier.dispose();
  });

  // =========================================================================
  // Push Flow
  // =========================================================================

  group('Push Flow', () {
    test('pushes pending operations to backend', () async {
      final op = _makeOp(recordId: 'r1');
      queue.enqueue(op);

      final summary = await engine.push();

      expect(summary.accepted, equals(1));
      expect(adapter.pushCalls, hasLength(1));
      expect(adapter.pushCalls.first.first.id, equals(op.id));
      // Queue should be empty after successful push.
      expect(queue.pendingCount, equals(0));
    });

    test('batches operations (configurable batch size)', () async {
      // Create engine with batch size of 2.
      final smallBatchEngine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        protocol: const SyncProtocol(maxBatchSize: 2),
      );

      // Enqueue 5 operations.
      for (var i = 0; i < 5; i++) {
        queue.enqueue(_makeOp(recordId: 'r$i', sequenceNumber: i));
      }

      await smallBatchEngine.push();

      // Should have been pushed in batches of 2 (3 batches: 2, 2, 1).
      expect(adapter.pushCalls, hasLength(3));
      expect(adapter.pushCalls[0], hasLength(2));
      expect(adapter.pushCalls[1], hasLength(2));
      expect(adapter.pushCalls[2], hasLength(1));

      smallBatchEngine.dispose();
    });

    test(
      'handles partial batch success (some accepted, some rejected)',
      () async {
        final op1 = _makeOp(recordId: 'r1', sequenceNumber: 0);
        final op2 = _makeOp(recordId: 'r2', sequenceNumber: 1);
        queue.enqueue(op1);
        queue.enqueue(op2);

        adapter.onPush = (ops) async => [
          PushResult(operationId: ops[0].id, status: PushStatus.accepted),
          PushResult(
            operationId: ops[1].id,
            status: PushStatus.rejected,
            errorMessage: 'Validation failed',
          ),
        ];

        final summary = await engine.push();

        expect(summary.accepted, equals(1));
        expect(summary.rejected, equals(1));
      },
    );

    test('marks accepted operations as synced', () async {
      final op = _makeOp(recordId: 'r1');
      queue.enqueue(op);

      adapter.onPush = (ops) async => [
        PushResult(operationId: ops[0].id, status: PushStatus.accepted),
      ];

      await engine.push();

      // The operation should have been removed from the queue (complete).
      expect(queue.length, equals(0));
    });

    test('queues rejected operations for retry', () async {
      final op = _makeOp(recordId: 'r1');
      queue.enqueue(op);

      adapter.onPush = (ops) async => [
        PushResult(
          operationId: ops[0].id,
          status: PushStatus.rejected,
          errorMessage: 'Server validation error',
        ),
      ];

      await engine.push();

      // The operation should still be in the queue (with incremented retry
      // count). OperationQueue.fail() sets it back to pending with a backoff.
      expect(queue.length, equals(1));
      final remaining = queue.all.first;
      expect(remaining.retryCount, equals(1));
    });

    test('invokes conflict marking for conflicted operations', () async {
      final op = _makeOp(recordId: 'r1');
      queue.enqueue(op);

      adapter.onPush = (ops) async => [
        PushResult(
          operationId: ops[0].id,
          status: PushStatus.conflicted,
          errorMessage: 'Version mismatch',
        ),
      ];

      final summary = await engine.push();

      expect(summary.conflicted, equals(1));
      expect(queue.conflicted, hasLength(1));
      expect(queue.conflicted.first.status, equals(SyncOpStatus.conflicted));
    });

    test('pauses push when offline', () async {
      final op = _makeOp(recordId: 'r1');
      queue.enqueue(op);

      engine.onConnectivityChanged(false);

      final summary = await engine.push();

      expect(summary.accepted, equals(0));
      // Adapter should never have been called.
      expect(adapter.pushCalls, isEmpty);
      // Operation should still be in the queue.
      expect(queue.pendingCount, equals(1));
    });

    test('resumes push when connectivity returns', () async {
      final op = _makeOp(recordId: 'r1');
      queue.enqueue(op);

      engine.onConnectivityChanged(false);
      // Going back online triggers a sync (push + pull) via unawaited.
      engine.onConnectivityChanged(true);

      // Give the async sync cycle time to complete.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(adapter.pushCalls, hasLength(1));
      expect(queue.pendingCount, equals(0));
    });

    test('respects rate limiting from backend', () async {
      final op1 = _makeOp(recordId: 'r1', sequenceNumber: 0);
      final op2 = _makeOp(recordId: 'r2', sequenceNumber: 1);
      queue.enqueue(op1);
      queue.enqueue(op2);

      // Use a small batch size so we get multiple push calls.
      final rateLimitEngine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        protocol: const SyncProtocol(maxBatchSize: 1),
      );

      adapter.onPush = (ops) async => [
        PushResult(
          operationId: ops[0].id,
          status: PushStatus.accepted,
          retryAfter: const Duration(seconds: 5),
        ),
      ];

      final summary = await rateLimitEngine.push();

      // Only the first batch should have been pushed; the second is deferred
      // due to rate limiting.
      expect(summary.accepted, equals(1));
      expect(adapter.pushCalls, hasLength(1));

      rateLimitEngine.dispose();
    });
  });

  // =========================================================================
  // Pull Flow
  // =========================================================================

  group('Pull Flow', () {
    test('pulls changes since last sync timestamp', () async {
      final serverTime = DateTime.utc(2025, 6, 1, 12, 0, 0);

      adapter.onPull =
          ({
            required String modelType,
            required DateTime since,
            int? limit,
          }) async {
            return PullResult(
              changes: [
                RemoteChange(
                  modelType: 'Todo',
                  recordId: 'r1',
                  type: OperationType.create,
                  data: {'title': 'New todo'},
                  serverTimestamp: serverTime,
                ),
              ],
              serverTimestamp: serverTime,
            );
          };

      final summary = await engine.pull(modelType: 'Todo');

      expect(summary.applied, equals(1));
      expect(summary.modelType, equals('Todo'));
      expect(adapter.pullCalls, hasLength(1));
      // First pull should use epoch (no previous sync).
      expect(
        adapter.pullCalls.first.since,
        equals(DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)),
      );
    });

    test('applies remote changes to pull summary', () async {
      adapter.onPull =
          ({
            required String modelType,
            required DateTime since,
            int? limit,
          }) async {
            return PullResult(
              changes: [
                RemoteChange(
                  modelType: 'Todo',
                  recordId: 'r1',
                  type: OperationType.create,
                  data: {'title': 'A'},
                  serverTimestamp: DateTime.now().toUtc(),
                ),
                RemoteChange(
                  modelType: 'Todo',
                  recordId: 'r2',
                  type: OperationType.update,
                  data: {'title': 'B'},
                  serverTimestamp: DateTime.now().toUtc(),
                ),
                RemoteChange(
                  modelType: 'Todo',
                  recordId: 'r3',
                  type: OperationType.delete,
                  data: {},
                  serverTimestamp: DateTime.now().toUtc(),
                ),
              ],
              serverTimestamp: DateTime.now().toUtc(),
            );
          };

      final summary = await engine.pull(modelType: 'Todo');

      expect(summary.applied, equals(3));
    });

    test('handles paginated pull (hasMore flag)', () async {
      var callCount = 0;

      adapter.onPull =
          ({
            required String modelType,
            required DateTime since,
            int? limit,
          }) async {
            callCount++;
            if (callCount == 1) {
              return PullResult(
                changes: [
                  RemoteChange(
                    modelType: 'Todo',
                    recordId: 'r1',
                    type: OperationType.create,
                    data: {'title': 'Page 1'},
                    serverTimestamp: DateTime.utc(2025, 6, 1),
                  ),
                ],
                serverTimestamp: DateTime.utc(2025, 6, 1),
                hasMore: true,
              );
            } else {
              return PullResult(
                changes: [
                  RemoteChange(
                    modelType: 'Todo',
                    recordId: 'r2',
                    type: OperationType.create,
                    data: {'title': 'Page 2'},
                    serverTimestamp: DateTime.utc(2025, 6, 2),
                  ),
                ],
                serverTimestamp: DateTime.utc(2025, 6, 2),
                hasMore: false,
              );
            }
          };

      final summary = await engine.pull(modelType: 'Todo');

      expect(summary.applied, equals(2));
      expect(adapter.pullCalls, hasLength(2));
    });

    test('updates lastSyncTimestamp after successful pull', () async {
      final serverTime = DateTime.utc(2025, 7, 1, 10, 0, 0);

      adapter.onPull =
          ({
            required String modelType,
            required DateTime since,
            int? limit,
          }) async {
            return PullResult(changes: [], serverTimestamp: serverTime);
          };

      await engine.pull(modelType: 'Todo');

      expect(engine.lastSyncTimestamps['Todo'], equals(serverTime));

      // A subsequent pull should use the updated timestamp.
      await engine.pull(modelType: 'Todo');
      expect(adapter.pullCalls.last.since, equals(serverTime));
    });

    test('does not update lastSyncTimestamp on failed pull', () async {
      adapter.onPull =
          ({
            required String modelType,
            required DateTime since,
            int? limit,
          }) async {
            throw Exception('Network error');
          };

      expect(() => engine.pull(modelType: 'Todo'), throwsA(isA<Exception>()));

      expect(engine.lastSyncTimestamps.containsKey('Todo'), isFalse);
    });
  });

  // =========================================================================
  // Full Sync Cycle
  // =========================================================================

  group('Full Sync Cycle', () {
    test('push then pull in correct order', () async {
      final callOrder = <String>[];

      adapter.onPush = (ops) async {
        callOrder.add('push');
        return ops
            .map(
              (op) =>
                  PushResult(operationId: op.id, status: PushStatus.accepted),
            )
            .toList();
      };

      adapter.onPull =
          ({
            required String modelType,
            required DateTime since,
            int? limit,
          }) async {
            callOrder.add('pull');
            return PullResult(
              changes: [],
              serverTimestamp: DateTime.now().toUtc(),
            );
          };

      queue.enqueue(_makeOp(recordId: 'r1'));

      await engine.sync();

      expect(callOrder, equals(['push', 'pull']));
    });

    test('handles empty push (nothing to send)', () async {
      // Queue is empty, but we still have a registered model type to pull.
      adapter.onPull =
          ({
            required String modelType,
            required DateTime since,
            int? limit,
          }) async {
            return PullResult(
              changes: [
                RemoteChange(
                  modelType: 'Todo',
                  recordId: 'r1',
                  type: OperationType.create,
                  data: {'title': 'Remote'},
                  serverTimestamp: DateTime.now().toUtc(),
                ),
              ],
              serverTimestamp: DateTime.now().toUtc(),
            );
          };

      final result = await engine.sync();

      expect(result.pushSummary.total, equals(0));
      expect(result.pullSummaries, hasLength(1));
      expect(result.pullSummaries.first.applied, equals(1));
    });

    test('handles empty pull (nothing new on server)', () async {
      queue.enqueue(_makeOp(recordId: 'r1'));

      final result = await engine.sync();

      expect(result.pushSummary.accepted, equals(1));
      expect(result.pullSummaries, hasLength(1));
      expect(result.pullSummaries.first.applied, equals(0));
    });

    test('sync is re-entrant safe (no double-sync)', () async {
      // Make push slow so we can test re-entrancy.
      adapter.onPush = (ops) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return ops
            .map(
              (op) =>
                  PushResult(operationId: op.id, status: PushStatus.accepted),
            )
            .toList();
      };

      queue.enqueue(_makeOp(recordId: 'r1'));

      // Fire two syncs concurrently.
      final future1 = engine.sync();
      final future2 = engine.sync();

      // The second call should return immediately with an empty result
      // (deferred).
      final result2 = await future2;
      expect(result2.pushSummary.total, equals(0));
      expect(result2.pullSummaries, isEmpty);

      // The first call completes normally.
      final result1 = await future1;
      expect(result1.pushSummary.accepted, equals(1));

      // The deferred sync runs after the first completes. Give it time.
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
  });

  // =========================================================================
  // Auto Sync
  // =========================================================================

  group('Auto Sync', () {
    test('triggers sync on connectivity change (offline -> online)', () async {
      queue.enqueue(_makeOp(recordId: 'r1'));

      engine.onConnectivityChanged(false);
      engine.onConnectivityChanged(true);

      // Give async sync time to execute.
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(adapter.pushCalls, hasLength(1));
    });

    test('triggers sync on local write (debounced)', () async {
      final debouncedEngine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        protocol: const SyncProtocol(maxBatchSize: 50),
        debounceDuration: const Duration(milliseconds: 100),
        modelTypes: ['Todo'],
      );

      queue.enqueue(_makeOp(recordId: 'r1'));

      // Signal multiple local writes in quick succession.
      debouncedEngine.onLocalWrite();
      debouncedEngine.onLocalWrite();
      debouncedEngine.onLocalWrite();

      // Wait for debounce to fire.
      await Future<void>.delayed(const Duration(milliseconds: 300));

      // Only one sync should have been triggered.
      expect(adapter.pushCalls, hasLength(1));

      debouncedEngine.dispose();
    });

    test('does not sync when paused', () async {
      queue.enqueue(_makeOp(recordId: 'r1'));

      engine.pauseSync();

      final result = await engine.sync();

      // Should return empty result without calling adapter.
      expect(result.pushSummary.total, equals(0));
      expect(adapter.pushCalls, isEmpty);
    });

    test('queues sync request during pause, executes on resume', () async {
      queue.enqueue(_makeOp(recordId: 'r1'));

      engine.pauseSync();

      // This sync request is queued (not executed).
      await engine.sync();
      expect(adapter.pushCalls, isEmpty);

      // Resume: the queued sync should fire.
      engine.resumeSync();

      // Give async sync time to execute.
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(adapter.pushCalls, hasLength(1));
    });
  });

  // =========================================================================
  // Error Handling
  // =========================================================================

  group('Error Handling', () {
    test('network timeout -> sets error status', () async {
      adapter.onPush = (ops) async {
        throw TimeoutException('Request timed out');
      };

      queue.enqueue(_makeOp(recordId: 'r1'));

      // Push handles the exception internally: it marks operations as failed
      // and sets the error status, but does not propagate the exception.
      final summary = await engine.push();

      // The push returned with zero accepted (error path).
      expect(summary.accepted, equals(0));
      expect(statusNotifier.current.state, equals(SyncState.error));
      expect(statusNotifier.current.errorMessage, contains('timed out'));
    });

    test('backend exception -> sets error status', () async {
      adapter.onPush = (ops) async {
        throw Exception('Internal server error');
      };

      queue.enqueue(_makeOp(recordId: 'r1'));

      final summary = await engine.push();

      expect(summary.accepted, equals(0));
      expect(statusNotifier.current.state, equals(SyncState.error));
      expect(
        statusNotifier.current.errorMessage,
        contains('Internal server error'),
      );
    });

    test(
      'partial failure in batch -> processes successful items, retries failed',
      () async {
        final op1 = _makeOp(recordId: 'r1', sequenceNumber: 0);
        final op2 = _makeOp(recordId: 'r2', sequenceNumber: 1);
        final op3 = _makeOp(recordId: 'r3', sequenceNumber: 2);
        queue.enqueue(op1);
        queue.enqueue(op2);
        queue.enqueue(op3);

        adapter.onPush = (ops) async {
          return [
            PushResult(operationId: ops[0].id, status: PushStatus.accepted),
            PushResult(
              operationId: ops[1].id,
              status: PushStatus.rejected,
              errorMessage: 'Bad data',
            ),
            PushResult(operationId: ops[2].id, status: PushStatus.accepted),
          ];
        };

        final summary = await engine.push();

        expect(summary.accepted, equals(2));
        expect(summary.rejected, equals(1));

        // op1 and op3 removed, op2 still in queue with retry.
        expect(queue.length, equals(1));
        expect(queue.all.first.retryCount, equals(1));
      },
    );
  });

  // =========================================================================
  // Sync Status
  // =========================================================================

  group('Sync Status', () {
    test("emits 'syncing' when sync starts", () async {
      final states = <SyncState>[];
      statusNotifier.stream.listen((status) {
        states.add(status.state);
      });

      await engine.sync();

      expect(states, contains(SyncState.syncing));
    });

    test("emits 'synced' when sync completes", () async {
      final states = <SyncState>[];
      statusNotifier.stream.listen((status) {
        states.add(status.state);
      });

      await engine.sync();

      // Allow stream events to be delivered.
      await Future<void>.delayed(Duration.zero);

      expect(states, contains(SyncState.synced));
      // The final state in the notifier should be synced.
      expect(statusNotifier.current.state, equals(SyncState.synced));
    });

    test("emits 'error' with details on failure", () async {
      adapter.onPush = (ops) async {
        throw Exception('Push failed');
      };

      queue.enqueue(_makeOp(recordId: 'r1'));

      final states = <SyncStatus>[];
      statusNotifier.stream.listen(states.add);

      try {
        await engine.sync();
      } catch (_) {
        // Expected.
      }

      final errorStatuses = states
          .where((s) => s.state == SyncState.error)
          .toList();
      expect(errorStatuses, isNotEmpty);
      expect(errorStatuses.last.errorMessage, contains('Push failed'));
    });

    test("emits 'offline' when no connectivity", () async {
      final states = <SyncState>[];
      statusNotifier.stream.listen((status) {
        states.add(status.state);
      });

      engine.onConnectivityChanged(false);

      // Allow stream events to be delivered.
      await Future<void>.delayed(Duration.zero);

      expect(states, contains(SyncState.offline));
      expect(statusNotifier.current.state, equals(SyncState.offline));
    });

    test('reports pendingOperations count', () async {
      queue.enqueue(_makeOp(recordId: 'r1'));
      queue.enqueue(_makeOp(recordId: 'r2'));

      final pendingCounts = <int>[];
      statusNotifier.stream.listen((status) {
        pendingCounts.add(status.pendingOperations);
      });

      await engine.sync();

      // After sync completes, pending should be 0.
      expect(pendingCounts.last, equals(0));
    });

    test('reports lastSyncedAt timestamp', () async {
      expect(statusNotifier.current.lastSyncedAt, isNull);

      await engine.sync();

      expect(statusNotifier.current.lastSyncedAt, isNotNull);
      // The timestamp should be recent (within the last few seconds).
      expect(
        DateTime.now().toUtc().difference(statusNotifier.current.lastSyncedAt!),
        lessThan(const Duration(seconds: 5)),
      );
    });

    test('reports conflicted records', () async {
      final op = _makeOp(recordId: 'conflict-record');
      queue.enqueue(op);

      adapter.onPush = (ops) async => [
        PushResult(
          operationId: ops[0].id,
          status: PushStatus.conflicted,
          errorMessage: 'Version conflict',
        ),
      ];

      await engine.push();

      expect(
        statusNotifier.current.conflictedRecords,
        contains('conflict-record'),
      );
    });
  });
}
