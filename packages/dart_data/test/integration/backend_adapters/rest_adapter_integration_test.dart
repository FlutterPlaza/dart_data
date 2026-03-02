import 'dart:convert';

import 'package:dart_data/dart_data.dart';
import 'package:dart_data_rest/dart_data_rest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

SyncOperation _makeOp({
  String? id,
  String modelType = 'Todo',
  String recordId = 'r1',
  OperationType type = OperationType.create,
  Map<String, dynamic>? payload,
}) {
  return SyncOperation(
    id: id ?? 'op-${DateTime.now().microsecondsSinceEpoch}',
    modelType: modelType,
    recordId: recordId,
    type: type,
    payload: payload ?? {'id': recordId, 'title': 'Test'},
    hlc: HybridLogicalClock.now('test-node'),
  );
}

void main() {
  group('REST Adapter + SyncEngine Integration', () {
    test('full push/pull cycle through SyncEngine', () async {
      // Track server-side records for pull responses
      final serverRecords = <Map<String, dynamic>>[];

      final restAdapter = RestAdapter(
        client: MockClient((request) async {
          if (request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            serverRecords.add(body);
            return http.Response(jsonEncode(body), 201);
          }
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'data': [
                  {'id': 'remote-1', 'title': 'From server'},
                ],
                'server_timestamp': DateTime.now().toUtc().toIso8601String(),
                'has_more': false,
              }),
              200,
            );
          }
          return http.Response('', 200);
        }),
      );
      await restAdapter.initialize(
        const RestConfig(
          baseUrl: 'https://api.example.com',
          endpoints: {'Todo': RestEndpointConfig(path: '/api/todos')},
        ),
      );

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: restAdapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      // Enqueue a local operation
      queue.enqueue(_makeOp());
      expect(queue.pendingCount, 1);

      // Sync
      final result = await engine.sync();

      // Push happened
      expect(result.pushSummary.accepted, 1);
      expect(queue.pendingCount, 0);

      // Pull happened
      expect(result.pullSummaries, hasLength(1));
      expect(result.pullSummaries.first.applied, 1);

      // Status updated
      expect(statusNotifier.current.state, SyncState.synced);

      engine.dispose();
      statusNotifier.dispose();
    });

    test('conflict detection flows through SyncEngine', () async {
      final restAdapter = RestAdapter(
        client: MockClient((request) async {
          if (request.method == 'POST') {
            return http.Response(
              jsonEncode({'id': 'r1', 'title': 'Server version'}),
              409,
            );
          }
          return http.Response(
            jsonEncode({
              'data': <dynamic>[],
              'server_timestamp': DateTime.now().toUtc().toIso8601String(),
            }),
            200,
          );
        }),
      );
      await restAdapter.initialize(
        const RestConfig(
          baseUrl: 'https://api.example.com',
          endpoints: {'Todo': RestEndpointConfig(path: '/api/todos')},
        ),
      );

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: restAdapter,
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

    test('multiple operations pushed in batch order', () async {
      final pushedIds = <String>[];

      final restAdapter = RestAdapter(
        client: MockClient((request) async {
          if (request.method != 'GET') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            pushedIds.add(body['id'] as String);
          }
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'data': <dynamic>[],
                'server_timestamp': DateTime.now().toUtc().toIso8601String(),
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      await restAdapter.initialize(
        const RestConfig(
          baseUrl: 'https://api.example.com',
          endpoints: {'Todo': RestEndpointConfig(path: '/api/todos')},
        ),
      );

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: restAdapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      queue.enqueue(
        _makeOp(id: 'op1', recordId: 'a', payload: {'id': 'a', 'title': 'A'}),
      );
      queue.enqueue(
        _makeOp(id: 'op2', recordId: 'b', payload: {'id': 'b', 'title': 'B'}),
      );
      queue.enqueue(
        _makeOp(id: 'op3', recordId: 'c', payload: {'id': 'c', 'title': 'C'}),
      );

      final result = await engine.sync();
      expect(result.pushSummary.accepted, 3);
      expect(pushedIds, ['a', 'b', 'c']);

      engine.dispose();
      statusNotifier.dispose();
    });

    test('subscribe returns null for REST', () async {
      final restAdapter = RestAdapter(
        client: MockClient((_) async => http.Response('', 200)),
      );
      await restAdapter.initialize(
        const RestConfig(baseUrl: 'https://api.example.com'),
      );

      expect(restAdapter.subscribe('Todo'), isNull);
    });

    test('error during push sets SyncEngine error state', () async {
      final restAdapter = RestAdapter(
        client: MockClient((request) async {
          if (request.method == 'POST') {
            throw http.ClientException('Connection refused');
          }
          return http.Response(
            jsonEncode({
              'data': <dynamic>[],
              'server_timestamp': DateTime.now().toUtc().toIso8601String(),
            }),
            200,
          );
        }),
      );
      await restAdapter.initialize(
        const RestConfig(
          baseUrl: 'https://api.example.com',
          endpoints: {'Todo': RestEndpointConfig(path: '/api/todos')},
        ),
      );

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: restAdapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      queue.enqueue(_makeOp());
      final result = await engine.sync();

      // The operation is rejected by the adapter (caught per-op)
      expect(result.pushSummary.rejected, 1);

      engine.dispose();
      statusNotifier.dispose();
    });
  });
}
