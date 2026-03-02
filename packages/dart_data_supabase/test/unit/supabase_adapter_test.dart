import 'dart:async';

import 'package:dart_data/dart_data.dart';
import 'package:dart_data_supabase/dart_data_supabase.dart';
import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Mock handlers
// ---------------------------------------------------------------------------

class MockPushHandler extends SupabasePushHandler {
  final List<SyncOperation> pushCalls = [];
  PushResult Function(SyncOperation)? onPush;

  MockPushHandler()
    : super(client: _throwingClient(), config: _defaultConfig());

  @override
  Future<PushResult> pushOne(SyncOperation op) async {
    pushCalls.add(op);
    if (onPush != null) return onPush!(op);
    return PushResult(operationId: op.id, status: PushStatus.accepted);
  }
}

class MockPullHandler extends SupabasePullHandler {
  final List<Map<String, dynamic>> pullCalls = [];
  PullResult Function(String modelType, DateTime since, int? limit)? onPull;

  MockPullHandler()
    : super(client: _throwingClient(), config: _defaultConfig());

  @override
  Future<PullResult> pull({
    required String modelType,
    required DateTime since,
    int? limit,
  }) async {
    pullCalls.add({'modelType': modelType, 'since': since, 'limit': limit});
    if (onPull != null) return onPull!(modelType, since, limit);
    return PullResult(changes: [], serverTimestamp: DateTime.now().toUtc());
  }
}

class MockRealtimeHandler extends SupabaseRealtimeHandler {
  final _controllers = <String, StreamController<RemoteChange>>{};

  MockRealtimeHandler()
    : super(client: _throwingClient(), config: _defaultConfig());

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
    _controllers.clear();
  }
}

class MockAuthHandler extends SupabaseAuthHandler {
  AuthToken Function(String email, String password)? onSignIn;
  AuthToken Function(String? refreshToken)? onRefresh;

  MockAuthHandler() : super(client: _throwingClient());

  @override
  Future<AuthToken> signInWithPassword({
    required String email,
    required String password,
  }) async {
    if (onSignIn != null) return onSignIn!(email, password);
    return const AuthToken(accessToken: 'mock-token');
  }

  @override
  Future<AuthToken> refreshSession(String? refreshToken) async {
    if (onRefresh != null) return onRefresh!(refreshToken);
    return const AuthToken(accessToken: 'refreshed-token');
  }
}

// We need a SupabaseClient to satisfy the handler constructors,
// but mock handlers override all methods so it's never called.
SupabaseClient _throwingClient() =>
    SupabaseClient('https://fake.supabase.co', 'fake-key');

SupabaseConfig _defaultConfig() => const SupabaseConfig(
  supabaseUrl: 'https://fake.supabase.co',
  supabaseAnonKey: 'fake-key',
  tableMapping: {'Todo': 'todos'},
);

SyncOperation _makeOp({
  String id = 'op-1',
  String modelType = 'Todo',
  String recordId = 'r1',
  OperationType type = OperationType.create,
  Map<String, dynamic>? payload,
}) {
  return SyncOperation(
    id: id,
    modelType: modelType,
    recordId: recordId,
    type: type,
    payload: payload ?? {'id': recordId, 'title': 'Test'},
    hlc: HybridLogicalClock.now('test-node'),
  );
}

void main() {
  group('SupabaseAdapter', () {
    late MockPushHandler pushHandler;
    late MockPullHandler pullHandler;
    late MockRealtimeHandler realtimeHandler;
    late MockAuthHandler authHandler;
    late SupabaseAdapter adapter;

    setUp(() async {
      pushHandler = MockPushHandler();
      pullHandler = MockPullHandler();
      realtimeHandler = MockRealtimeHandler();
      authHandler = MockAuthHandler();
      adapter = SupabaseAdapter(
        pushHandler: pushHandler,
        pullHandler: pullHandler,
        realtimeHandler: realtimeHandler,
        authHandler: authHandler,
      );
      await adapter.initialize(_defaultConfig());
    });

    tearDown(() async {
      await realtimeHandler.dispose();
      await adapter.dispose();
    });

    group('initialize', () {
      test('accepts SupabaseConfig', () async {
        final a = SupabaseAdapter(
          pushHandler: pushHandler,
          pullHandler: pullHandler,
          realtimeHandler: realtimeHandler,
          authHandler: authHandler,
        );
        await a.initialize(_defaultConfig());
        // If no exception, it's accepted.
      });

      test('rejects non-SupabaseConfig', () {
        final a = SupabaseAdapter();
        expect(() => a.initialize(const BackendConfig()), throwsArgumentError);
      });

      test('throws StateError if push called before initialize', () {
        final a = SupabaseAdapter();
        expect(() => a.push([_makeOp()]), throwsStateError);
      });
    });

    group('push', () {
      test('delegates to push handler', () async {
        final results = await adapter.push([_makeOp()]);
        expect(results, hasLength(1));
        expect(results.first.status, PushStatus.accepted);
        expect(pushHandler.pushCalls, hasLength(1));
      });

      test('handles create operations', () async {
        final op = _makeOp(type: OperationType.create);
        final results = await adapter.push([op]);
        expect(results.first.status, PushStatus.accepted);
        expect(pushHandler.pushCalls.first.type, OperationType.create);
      });

      test('handles update operations', () async {
        final op = _makeOp(type: OperationType.update);
        final results = await adapter.push([op]);
        expect(results.first.status, PushStatus.accepted);
        expect(pushHandler.pushCalls.first.type, OperationType.update);
      });

      test('handles delete operations', () async {
        final op = _makeOp(type: OperationType.delete);
        final results = await adapter.push([op]);
        expect(results.first.status, PushStatus.accepted);
        expect(pushHandler.pushCalls.first.type, OperationType.delete);
      });

      test('handles conflict from handler', () async {
        pushHandler.onPush = (op) => PushResult(
          operationId: op.id,
          status: PushStatus.conflicted,
          serverVersion: {'id': 'r1', 'title': 'Server'},
          errorMessage: 'unique_violation',
        );

        final results = await adapter.push([_makeOp()]);
        expect(results.first.status, PushStatus.conflicted);
        expect(results.first.serverVersion!['title'], 'Server');
      });

      test('handles rejection from handler', () async {
        pushHandler.onPush = (op) => PushResult(
          operationId: op.id,
          status: PushStatus.rejected,
          errorMessage: 'Validation error',
        );

        final results = await adapter.push([_makeOp()]);
        expect(results.first.status, PushStatus.rejected);
      });

      test('pushes multiple operations sequentially', () async {
        final results = await adapter.push([
          _makeOp(id: 'op-1'),
          _makeOp(id: 'op-2', recordId: 'r2'),
          _makeOp(id: 'op-3', recordId: 'r3'),
        ]);

        expect(results, hasLength(3));
        expect(pushHandler.pushCalls, hasLength(3));
      });

      test('catches handler exceptions as rejected', () async {
        pushHandler.onPush = (_) => throw Exception('Network error');

        final results = await adapter.push([_makeOp()]);
        expect(results.first.status, PushStatus.rejected);
        expect(results.first.errorMessage, contains('Network error'));
      });
    });

    group('pull', () {
      test('delegates to pull handler', () async {
        final since = DateTime.utc(2024, 1, 1);
        final result = await adapter.pull(modelType: 'Todo', since: since);

        expect(pullHandler.pullCalls, hasLength(1));
        expect(pullHandler.pullCalls.first['modelType'], 'Todo');
        expect(result.changes, isEmpty);
      });

      test('returns changes from handler', () async {
        pullHandler.onPull = (modelType, since, limit) => PullResult(
          changes: [
            RemoteChange(
              modelType: modelType,
              recordId: 'r1',
              type: OperationType.update,
              data: {'id': 'r1', 'title': 'From server'},
              serverTimestamp: DateTime.now().toUtc(),
            ),
          ],
          serverTimestamp: DateTime.now().toUtc(),
        );

        final result = await adapter.pull(
          modelType: 'Todo',
          since: DateTime.utc(2024),
        );
        expect(result.changes, hasLength(1));
        expect(result.changes.first.data['title'], 'From server');
      });

      test('passes limit to handler', () async {
        await adapter.pull(
          modelType: 'Todo',
          since: DateTime.utc(2024),
          limit: 50,
        );
        expect(pullHandler.pullCalls.first['limit'], 50);
      });
    });

    group('subscribe', () {
      test('returns stream from realtime handler', () {
        final stream = adapter.subscribe('Todo');
        expect(stream, isNotNull);
      });

      test('receives remote changes', () async {
        final stream = adapter.subscribe('Todo')!;
        final change = RemoteChange(
          modelType: 'Todo',
          recordId: 'r1',
          type: OperationType.create,
          data: {'id': 'r1', 'title': 'New'},
          serverTimestamp: DateTime.now().toUtc(),
        );

        final future = stream.first;
        realtimeHandler.emitChange('Todo', change);
        final received = await future;

        expect(received.recordId, 'r1');
        expect(received.type, OperationType.create);
      });
    });

    group('authenticate', () {
      test('delegates to auth handler', () async {
        authHandler.onSignIn = (email, password) {
          expect(email, 'alice@example.com');
          expect(password, 'secret');
          return const AuthToken(
            accessToken: 'sup-tok',
            refreshToken: 'sup-ref',
          );
        };

        final token = await adapter.authenticate(
          const AuthCredentials({
            'email': 'alice@example.com',
            'password': 'secret',
          }),
        );
        expect(token.accessToken, 'sup-tok');
      });

      test('throws on missing email/password', () {
        expect(
          () => adapter.authenticate(const AuthCredentials({'key': 'val'})),
          throwsArgumentError,
        );
      });
    });

    group('refreshToken', () {
      test('delegates to auth handler', () async {
        authHandler.onRefresh = (refreshToken) {
          expect(refreshToken, 'old-ref');
          return const AuthToken(
            accessToken: 'new-tok',
            refreshToken: 'new-ref',
          );
        };

        final token = await adapter.refreshToken(
          const AuthToken(accessToken: 'expired', refreshToken: 'old-ref'),
        );
        expect(token.accessToken, 'new-tok');
      });
    });
  });
}
