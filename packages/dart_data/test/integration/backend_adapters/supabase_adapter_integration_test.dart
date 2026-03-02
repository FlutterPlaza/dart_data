import 'dart:async';

import 'package:dart_data/dart_data.dart';
import 'package:dart_data_supabase/dart_data_supabase.dart';
import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Mock handlers (same pattern as unit tests)
// ---------------------------------------------------------------------------

SupabaseClient _fakeClient() =>
    SupabaseClient('https://fake.supabase.co', 'fake-key');

SupabaseConfig _defaultConfig() => const SupabaseConfig(
  supabaseUrl: 'https://fake.supabase.co',
  supabaseAnonKey: 'fake-key',
  tableMapping: {'Todo': 'todos', 'User': 'users'},
);

class MockPushHandler extends SupabasePushHandler {
  PushResult Function(SyncOperation)? onPush;

  MockPushHandler() : super(client: _fakeClient(), config: _defaultConfig());

  @override
  Future<PushResult> pushOne(SyncOperation op) async {
    if (onPush != null) return onPush!(op);
    return PushResult(operationId: op.id, status: PushStatus.accepted);
  }
}

class MockPullHandler extends SupabasePullHandler {
  PullResult Function(String, DateTime, int?)? onPull;

  MockPullHandler() : super(client: _fakeClient(), config: _defaultConfig());

  @override
  Future<PullResult> pull({
    required String modelType,
    required DateTime since,
    int? limit,
  }) async {
    if (onPull != null) return onPull!(modelType, since, limit);
    return PullResult(changes: [], serverTimestamp: DateTime.now().toUtc());
  }
}

class MockRealtimeHandler extends SupabaseRealtimeHandler {
  final _controllers = <String, StreamController<RemoteChange>>{};

  MockRealtimeHandler()
    : super(client: _fakeClient(), config: _defaultConfig());

  @override
  Stream<RemoteChange> subscribe(String modelType) {
    _controllers[modelType] ??= StreamController<RemoteChange>.broadcast();
    return _controllers[modelType]!.stream;
  }

  void emitChange(String modelType, RemoteChange change) {
    _controllers[modelType]?.add(change);
  }

  @override
  Future<void> dispose() async {
    for (final c in _controllers.values) {
      await c.close();
    }
  }
}

class MockAuthHandler extends SupabaseAuthHandler {
  MockAuthHandler() : super(client: _fakeClient());

  @override
  Future<AuthToken> signInWithPassword({
    required String email,
    required String password,
  }) async {
    return const AuthToken(accessToken: 'mock-tok');
  }

  @override
  Future<AuthToken> refreshSession(String? refreshToken) async {
    return const AuthToken(accessToken: 'refreshed-tok');
  }
}

SyncOperation _makeOp({
  String? id,
  String modelType = 'Todo',
  String recordId = 'r1',
  OperationType type = OperationType.create,
}) {
  return SyncOperation(
    id: id ?? 'op-${DateTime.now().microsecondsSinceEpoch}',
    modelType: modelType,
    recordId: recordId,
    type: type,
    payload: {'id': recordId, 'title': 'Test'},
    hlc: HybridLogicalClock.now('test-node'),
  );
}

void main() {
  group('Supabase Adapter + SyncEngine Integration', () {
    late MockPushHandler pushHandler;
    late MockPullHandler pullHandler;
    late MockRealtimeHandler realtimeHandler;
    late MockAuthHandler authHandler;

    setUp(() {
      pushHandler = MockPushHandler();
      pullHandler = MockPullHandler();
      realtimeHandler = MockRealtimeHandler();
      authHandler = MockAuthHandler();
    });

    tearDown(() async {
      await realtimeHandler.dispose();
    });

    test('full push/pull cycle through SyncEngine', () async {
      pullHandler.onPull = (modelType, since, limit) => PullResult(
        changes: [
          RemoteChange(
            modelType: modelType,
            recordId: 'remote-1',
            type: OperationType.create,
            data: {'id': 'remote-1', 'title': 'From Supabase'},
            serverTimestamp: DateTime.now().toUtc(),
          ),
        ],
        serverTimestamp: DateTime.now().toUtc(),
      );

      final adapter = SupabaseAdapter(
        pushHandler: pushHandler,
        pullHandler: pullHandler,
        realtimeHandler: realtimeHandler,
        authHandler: authHandler,
      );
      await adapter.initialize(_defaultConfig());

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      queue.enqueue(_makeOp());
      final result = await engine.sync();

      expect(result.pushSummary.accepted, 1);
      expect(result.pullSummaries, hasLength(1));
      expect(result.pullSummaries.first.applied, 1);
      expect(statusNotifier.current.state, SyncState.synced);

      engine.dispose();
      statusNotifier.dispose();
    });

    test('real-time changes flow through subscribe', () async {
      final adapter = SupabaseAdapter(
        pushHandler: pushHandler,
        pullHandler: pullHandler,
        realtimeHandler: realtimeHandler,
        authHandler: authHandler,
      );
      await adapter.initialize(_defaultConfig());

      final stream = adapter.subscribe('Todo');
      expect(stream, isNotNull);

      final change = RemoteChange(
        modelType: 'Todo',
        recordId: 'live-1',
        type: OperationType.create,
        data: {'id': 'live-1', 'title': 'Live update'},
        serverTimestamp: DateTime.now().toUtc(),
      );

      final future = stream!.first;
      realtimeHandler.emitChange('Todo', change);
      final received = await future;

      expect(received.recordId, 'live-1');
      expect(received.data['title'], 'Live update');
    });

    test('conflict from push handler flows through SyncEngine', () async {
      pushHandler.onPush = (op) => PushResult(
        operationId: op.id,
        status: PushStatus.conflicted,
        serverVersion: {'id': 'r1', 'title': 'Server wins'},
        errorMessage: '23505: unique_violation',
      );

      final adapter = SupabaseAdapter(
        pushHandler: pushHandler,
        pullHandler: pullHandler,
        realtimeHandler: realtimeHandler,
        authHandler: authHandler,
      );
      await adapter.initialize(_defaultConfig());

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      queue.enqueue(_makeOp());
      final result = await engine.sync();

      expect(result.pushSummary.conflicted, 1);

      engine.dispose();
      statusNotifier.dispose();
    });

    test('multi-model sync pulls all registered types', () async {
      final pulledTypes = <String>[];
      pullHandler.onPull = (modelType, since, limit) {
        pulledTypes.add(modelType);
        return PullResult(changes: [], serverTimestamp: DateTime.now().toUtc());
      };

      final adapter = SupabaseAdapter(
        pushHandler: pushHandler,
        pullHandler: pullHandler,
        realtimeHandler: realtimeHandler,
        authHandler: authHandler,
      );
      await adapter.initialize(_defaultConfig());

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo', 'User'],
      );

      final result = await engine.sync();
      expect(result.pullSummaries, hasLength(2));
      expect(pulledTypes, ['Todo', 'User']);

      engine.dispose();
      statusNotifier.dispose();
    });

    test('error during push rejected per-operation', () async {
      var count = 0;
      pushHandler.onPush = (op) {
        count++;
        if (count == 2) throw Exception('Connection lost');
        return PushResult(operationId: op.id, status: PushStatus.accepted);
      };

      final adapter = SupabaseAdapter(
        pushHandler: pushHandler,
        pullHandler: pullHandler,
        realtimeHandler: realtimeHandler,
        authHandler: authHandler,
      );
      await adapter.initialize(_defaultConfig());

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: adapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      queue.enqueue(_makeOp(id: 'op1'));
      queue.enqueue(_makeOp(id: 'op2', recordId: 'r2'));
      queue.enqueue(_makeOp(id: 'op3', recordId: 'r3'));

      final result = await engine.sync();
      expect(result.pushSummary.accepted, 2);
      expect(result.pushSummary.rejected, 1);

      engine.dispose();
      statusNotifier.dispose();
    });
  });
}
