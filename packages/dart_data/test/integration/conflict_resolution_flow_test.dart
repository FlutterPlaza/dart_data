import 'package:dart_data/src/backend/backend_adapter.dart';
import 'package:dart_data/src/backend/sync_protocol.dart';
import 'package:dart_data/src/conflict/conflict_log.dart';
import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/conflict/strategies/client_wins.dart';
import 'package:dart_data/src/conflict/strategies/field_level_merge.dart';
import 'package:dart_data/src/conflict/strategies/last_write_wins.dart';
import 'package:dart_data/src/conflict/strategies/manual.dart';
import 'package:dart_data/src/conflict/strategies/server_wins.dart';
import 'package:dart_data/src/conflict/strategies/three_way_merge.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/operation_queue.dart';
import 'package:dart_data/src/sync/sync_engine.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:dart_data/src/sync/sync_status.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Mock BackendAdapter
// ---------------------------------------------------------------------------

class MockBackendAdapter implements BackendAdapter {
  Future<List<PushResult>> Function(List<SyncOperation> operations)? onPush;
  Future<PullResult> Function({
    required String modelType,
    required DateTime since,
    int? limit,
  })?
  onPull;

  final List<List<SyncOperation>> pushCalls = [];

  @override
  Future<void> initialize(BackendConfig config) async {}

  @override
  Future<List<PushResult>> push(List<SyncOperation> operations) async {
    pushCalls.add(operations);
    if (onPush != null) return onPush!(operations);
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
    if (onPull != null) {
      return onPull!(modelType: modelType, since: since, limit: limit);
    }
    return PullResult(changes: [], serverTimestamp: DateTime.now().toUtc());
  }

  @override
  Stream<RemoteChange>? subscribe(String modelType) => null;

  @override
  Future<AuthToken> authenticate(AuthCredentials credentials) async {
    return const AuthToken(accessToken: 'mock');
  }

  @override
  Future<AuthToken> refreshToken(AuthToken token) async {
    return const AuthToken(accessToken: 'mock-refreshed');
  }

  @override
  Future<void> dispose() async {}
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

ConflictResolverFactory _createFactory({ConflictResolver? manual}) {
  final factory = ConflictResolverFactory();
  factory.register(
    ConflictStrategy.lastWriteWins,
    const LastWriteWinsResolver(),
  );
  factory.register(ConflictStrategy.serverWins, const ServerWinsResolver());
  factory.register(ConflictStrategy.clientWins, const ClientWinsResolver());
  factory.register(
    ConflictStrategy.fieldLevelMerge,
    const FieldLevelMergeResolver(),
  );
  factory.register(
    ConflictStrategy.threeWayMerge,
    const ThreeWayMergeResolver(),
  );
  if (manual != null) {
    factory.register(ConflictStrategy.manual, manual);
  }
  return factory;
}

SyncOperation _makeOp({
  String? id,
  String modelType = 'Todo',
  String recordId = 'r1',
  OperationType type = OperationType.update,
  Map<String, dynamic>? payload,
  Set<String>? changedFields,
  HybridLogicalClock? hlc,
  int sequenceNumber = 0,
}) {
  final p = payload ?? {'title': 'Local'};
  return SyncOperation(
    id: id,
    modelType: modelType,
    recordId: recordId,
    type: type,
    payload: p,
    changedFields: changedFields ?? p.keys.toSet(),
    hlc:
        hlc ??
        const HybridLogicalClock(
          wallTime: 2000,
          logicalCounter: 0,
          nodeId: 'client',
        ),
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
  late ConflictLog conflictLog;

  setUp(() {
    adapter = MockBackendAdapter();
    queue = OperationQueue(protocol: const SyncProtocol(maxBatchSize: 50));
    statusNotifier = SyncStatusNotifier();
    conflictLog = ConflictLog();
  });

  tearDown(() {
    statusNotifier.dispose();
  });

  group('Conflict Resolution Integration', () {
    test(
      'push with LWW resolver auto-resolves conflicts and re-queues',
      () async {
        final engine = SyncEngine(
          adapter: adapter,
          queue: queue,
          statusNotifier: statusNotifier,
          resolverFactory: _createFactory(),
          conflictLog: conflictLog,
          defaultConflictStrategy: ConflictStrategy.lastWriteWins,
          modelTypes: ['Todo'],
        );

        final op = _makeOp(
          hlc: const HybridLogicalClock(
            wallTime: 3000,
            logicalCounter: 0,
            nodeId: 'client',
          ),
        );
        queue.enqueue(op);

        // First push: return conflicted with server version.
        var pushCount = 0;
        adapter.onPush = (ops) async {
          pushCount++;
          if (pushCount == 1) {
            return [
              PushResult(
                operationId: ops[0].id,
                status: PushStatus.conflicted,
                serverVersion: {'title': 'Server'},
              ),
            ];
          }
          // Second push: accept the resolved operation.
          return ops
              .map(
                (o) =>
                    PushResult(operationId: o.id, status: PushStatus.accepted),
              )
              .toList();
        };

        final summary = await engine.push();

        // The conflict was resolved (LWW: client newer), so it was re-queued.
        expect(summary.resolved, equals(1));
        expect(summary.conflicted, equals(0));
        // The re-queued operation was pushed in the next iteration.
        expect(summary.accepted, equals(1));
        // The conflict log should have one entry.
        expect(conflictLog.length, equals(1));
        expect(
          conflictLog.records.first.outcome,
          equals(ConflictOutcome.resolved),
        );

        engine.dispose();
      },
    );

    test('push without resolver factory marks conflicts as before', () async {
      final engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        // No resolverFactory.
        modelTypes: ['Todo'],
      );

      final op = _makeOp();
      queue.enqueue(op);

      adapter.onPush = (ops) async => [
        PushResult(
          operationId: ops[0].id,
          status: PushStatus.conflicted,
          serverVersion: {'title': 'Server'},
          errorMessage: 'Version mismatch',
        ),
      ];

      final summary = await engine.push();

      expect(summary.conflicted, equals(1));
      expect(summary.resolved, equals(0));
      expect(queue.conflicted, hasLength(1));

      engine.dispose();
    });

    test('per-model strategy override works', () async {
      final engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        resolverFactory: _createFactory(),
        conflictLog: conflictLog,
        defaultConflictStrategy: ConflictStrategy.lastWriteWins,
        modelConflictStrategies: {'Todo': ConflictStrategy.serverWins},
        modelTypes: ['Todo'],
      );

      final op = _makeOp(
        payload: {'title': 'Client'},
        hlc: const HybridLogicalClock(
          wallTime: 9999,
          logicalCounter: 0,
          nodeId: 'client',
        ),
      );
      queue.enqueue(op);

      var pushCount = 0;
      late Map<String, dynamic> resolvedPayload;
      adapter.onPush = (ops) async {
        pushCount++;
        if (pushCount == 1) {
          return [
            PushResult(
              operationId: ops[0].id,
              status: PushStatus.conflicted,
              serverVersion: {'title': 'Server'},
            ),
          ];
        }
        // Capture the resolved payload.
        resolvedPayload = ops[0].payload;
        return ops
            .map(
              (o) => PushResult(operationId: o.id, status: PushStatus.accepted),
            )
            .toList();
      };

      await engine.push();

      // Despite client having a much newer HLC, server wins because
      // the model-level override is set to serverWins.
      expect(resolvedPayload, equals({'title': 'Server'}));
      expect(
        conflictLog.records.first.strategy,
        equals(ConflictStrategy.serverWins),
      );

      engine.dispose();
    });

    test('manual resolver with callback integrates into push flow', () async {
      final manualResolver = ManualResolver(
        callback: (ctx) async {
          // User picks a custom merge.
          return const ConflictResult.resolved(
            data: {'title': 'Manually merged'},
            strategy: ConflictStrategy.manual,
          );
        },
      );

      final engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        resolverFactory: _createFactory(manual: manualResolver),
        conflictLog: conflictLog,
        defaultConflictStrategy: ConflictStrategy.manual,
        modelTypes: ['Todo'],
      );

      final op = _makeOp();
      queue.enqueue(op);

      var pushCount = 0;
      late Map<String, dynamic> resolvedPayload;
      adapter.onPush = (ops) async {
        pushCount++;
        if (pushCount == 1) {
          return [
            PushResult(
              operationId: ops[0].id,
              status: PushStatus.conflicted,
              serverVersion: {'title': 'Server'},
            ),
          ];
        }
        resolvedPayload = ops[0].payload;
        return ops
            .map(
              (o) => PushResult(operationId: o.id, status: PushStatus.accepted),
            )
            .toList();
      };

      await engine.push();

      expect(resolvedPayload, equals({'title': 'Manually merged'}));
      expect(conflictLog.length, equals(1));

      engine.dispose();
    });

    test('base versions are tracked across push and pull', () async {
      final engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        resolverFactory: _createFactory(),
        conflictLog: conflictLog,
        defaultConflictStrategy: ConflictStrategy.threeWayMerge,
        modelTypes: ['Todo'],
      );

      // Push an operation that gets accepted.
      final op = _makeOp(
        payload: {'title': 'Created', 'status': 'open'},
        changedFields: {'title', 'status'},
        type: OperationType.create,
      );
      queue.enqueue(op);

      await engine.push();

      // Base version should be stored.
      expect(
        engine.getBaseVersion('Todo', 'r1'),
        equals({'title': 'Created', 'status': 'open'}),
      );

      // Pull updates the base version.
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
                  type: OperationType.update,
                  data: {'title': 'Updated remotely', 'status': 'open'},
                  serverTimestamp: DateTime.now().toUtc(),
                  changedFields: {'title'},
                ),
              ],
              serverTimestamp: DateTime.now().toUtc(),
            );
          };

      await engine.pull(modelType: 'Todo');

      expect(
        engine.getBaseVersion('Todo', 'r1'),
        equals({'title': 'Updated remotely', 'status': 'open'}),
      );

      engine.dispose();
    });
  });
}
