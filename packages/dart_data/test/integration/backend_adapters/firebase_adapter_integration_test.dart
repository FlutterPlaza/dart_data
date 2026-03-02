import 'dart:convert';

import 'package:dart_data/dart_data.dart';
import 'package:dart_data_firebase/dart_data_firebase.dart';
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

String _firestoreDocResponse(
  String collection,
  String docId,
  Map<String, dynamic> fields,
) {
  final firestoreFields = <String, dynamic>{};
  for (final entry in fields.entries) {
    if (entry.value is String) {
      firestoreFields[entry.key] = {'stringValue': entry.value};
    } else if (entry.value is int) {
      firestoreFields[entry.key] = {'integerValue': entry.value.toString()};
    } else if (entry.value is bool) {
      firestoreFields[entry.key] = {'booleanValue': entry.value};
    }
  }
  return jsonEncode({
    'name':
        'projects/test-project/databases/(default)/documents/$collection/$docId',
    'fields': firestoreFields,
  });
}

void main() {
  group('Firebase Adapter + SyncEngine Integration', () {
    test('full push/pull cycle through SyncEngine', () async {
      final firebaseAdapter = FirebaseAdapter(
        client: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.toString().contains('runQuery')) {
            return http.Response(
              jsonEncode([
                {
                  'document': {
                    'name':
                        'projects/test-project/databases/(default)/documents/todos/remote-1',
                    'fields': {
                      'title': {'stringValue': 'From Firebase'},
                    },
                  },
                },
              ]),
              200,
            );
          }
          if (request.method == 'POST') {
            return http.Response(
              _firestoreDocResponse('todos', 'r1', {'title': 'Test'}),
              200,
            );
          }
          return http.Response('', 200);
        }),
      );
      await firebaseAdapter.initialize(
        const FirebaseConfig(
          projectId: 'test-project',
          apiKey: 'test-key',
          collectionMapping: {'Todo': 'todos'},
        ),
      );

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: firebaseAdapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      queue.enqueue(_makeOp());
      final result = await engine.sync();

      expect(result.pushSummary.accepted, 1);
      expect(queue.pendingCount, 0);
      expect(result.pullSummaries, hasLength(1));
      expect(result.pullSummaries.first.applied, 1);
      expect(statusNotifier.current.state, SyncState.synced);

      engine.dispose();
      statusNotifier.dispose();
    });

    test('conflict detection with Firestore 409', () async {
      var callCount = 0;
      final firebaseAdapter = FirebaseAdapter(
        client: MockClient((request) async {
          callCount++;
          if (callCount == 1 && request.method == 'POST') {
            return http.Response('{"error": "ALREADY_EXISTS"}', 409);
          }
          if (callCount == 2 && request.method == 'GET') {
            return http.Response(
              _firestoreDocResponse('todos', 'r1', {'title': 'Server version'}),
              200,
            );
          }
          if (request.url.toString().contains('runQuery')) {
            return http.Response(jsonEncode([]), 200);
          }
          return http.Response('{}', 200);
        }),
      );
      await firebaseAdapter.initialize(
        const FirebaseConfig(
          projectId: 'test-project',
          apiKey: 'test-key',
          collectionMapping: {'Todo': 'todos'},
        ),
      );

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: firebaseAdapter,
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

    test('subscribe returns null for Firebase REST adapter', () async {
      final firebaseAdapter = FirebaseAdapter(
        client: MockClient((_) async => http.Response('', 200)),
      );
      await firebaseAdapter.initialize(
        const FirebaseConfig(projectId: 'test-project', apiKey: 'test-key'),
      );

      expect(firebaseAdapter.subscribe('Todo'), isNull);
    });

    test('Firestore document mapper round-trips through push/pull', () async {
      Map<String, dynamic>? capturedFields;

      final firebaseAdapter = FirebaseAdapter(
        client: MockClient((request) async {
          if (request.method == 'POST' &&
              !request.url.toString().contains('runQuery')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            capturedFields = body['fields'] as Map<String, dynamic>?;
            return http.Response(
              _firestoreDocResponse('todos', 'r1', {'title': 'Test'}),
              200,
            );
          }
          if (request.url.toString().contains('runQuery')) {
            return http.Response(jsonEncode([]), 200);
          }
          return http.Response('', 200);
        }),
      );
      await firebaseAdapter.initialize(
        const FirebaseConfig(
          projectId: 'test-project',
          apiKey: 'test-key',
          collectionMapping: {'Todo': 'todos'},
        ),
      );

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: firebaseAdapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      queue.enqueue(
        _makeOp(payload: {'title': 'Hello', 'priority': 5, 'done': false}),
      );
      await engine.sync();

      // Verify Firestore typed-value encoding was used
      expect(capturedFields, isNotNull);
      expect(capturedFields!['title'], {'stringValue': 'Hello'});
      expect(capturedFields!['priority'], {'integerValue': '5'});
      expect(capturedFields!['done'], {'booleanValue': false});

      engine.dispose();
      statusNotifier.dispose();
    });

    test('multiple operations in single sync cycle', () async {
      final methods = <String>[];
      final firebaseAdapter = FirebaseAdapter(
        client: MockClient((request) async {
          methods.add(request.method);
          if (request.method == 'DELETE') {
            return http.Response('', 200);
          }
          if (request.url.toString().contains('runQuery')) {
            return http.Response(jsonEncode([]), 200);
          }
          return http.Response(
            _firestoreDocResponse('todos', 'r1', {'title': 'Test'}),
            200,
          );
        }),
      );
      await firebaseAdapter.initialize(
        const FirebaseConfig(
          projectId: 'test-project',
          apiKey: 'test-key',
          collectionMapping: {'Todo': 'todos'},
        ),
      );

      final queue = OperationQueue();
      final statusNotifier = SyncStatusNotifier();
      final engine = SyncEngine(
        adapter: firebaseAdapter,
        queue: queue,
        statusNotifier: statusNotifier,
        modelTypes: ['Todo'],
      );

      queue.enqueue(_makeOp(id: 'op1', type: OperationType.create));
      queue.enqueue(
        _makeOp(id: 'op2', recordId: 'r2', type: OperationType.update),
      );
      queue.enqueue(
        _makeOp(id: 'op3', recordId: 'r3', type: OperationType.delete),
      );

      final result = await engine.sync();
      expect(result.pushSummary.accepted, 3);

      engine.dispose();
      statusNotifier.dispose();
    });
  });
}
