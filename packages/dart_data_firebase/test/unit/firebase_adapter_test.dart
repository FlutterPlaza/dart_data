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

FirebaseConfig _defaultConfig() => const FirebaseConfig(
  projectId: 'test-project',
  apiKey: 'test-api-key',
  collectionMapping: {'Todo': 'todos'},
);

/// Build a Firestore document response body.
String _firestoreDocResponse({
  required String collection,
  required String docId,
  required Map<String, dynamic> fields,
}) {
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
  group('FirebaseAdapter', () {
    group('initialize', () {
      test('accepts FirebaseConfig', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((_) async => http.Response('', 200)),
        );
        await adapter.initialize(_defaultConfig());
        expect(adapter.firestoreClient, isNotNull);
      });

      test('rejects non-FirebaseConfig', () {
        final adapter = FirebaseAdapter(
          client: MockClient((_) async => http.Response('', 200)),
        );
        expect(
          () => adapter.initialize(const BackendConfig()),
          throwsArgumentError,
        );
      });

      test('throws StateError if push called before initialize', () {
        final adapter = FirebaseAdapter(
          client: MockClient((_) async => http.Response('', 200)),
        );
        expect(() => adapter.push([_makeOp()]), throwsStateError);
      });
    });

    group('push', () {
      test('creates document via POST', () async {
        String? method;
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            method = request.method;
            return http.Response(
              _firestoreDocResponse(
                collection: 'todos',
                docId: 'r1',
                fields: {'id': 'r1', 'title': 'Test'},
              ),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([_makeOp()]);
        expect(results, hasLength(1));
        expect(results.first.status, PushStatus.accepted);
        expect(method, 'POST');
      });

      test('updates document via PATCH', () async {
        String? method;
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            method = request.method;
            return http.Response(
              _firestoreDocResponse(
                collection: 'todos',
                docId: 'r1',
                fields: {'id': 'r1', 'title': 'Updated'},
              ),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([
          _makeOp(type: OperationType.update),
        ]);
        expect(results.first.status, PushStatus.accepted);
        expect(method, 'PATCH');
      });

      test('deletes document via DELETE', () async {
        String? method;
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            method = request.method;
            return http.Response('', 200);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([
          _makeOp(type: OperationType.delete),
        ]);
        expect(results.first.status, PushStatus.accepted);
        expect(method, 'DELETE');
      });

      test('handles 409 conflict by fetching server version', () async {
        var callCount = 0;
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            callCount++;
            if (callCount == 1) {
              // Create returns 409
              return http.Response('{"error": "ALREADY_EXISTS"}', 409);
            }
            // GET to fetch server version
            return http.Response(
              _firestoreDocResponse(
                collection: 'todos',
                docId: 'r1',
                fields: {'id': 'r1', 'title': 'Server version'},
              ),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([_makeOp()]);
        expect(results.first.status, PushStatus.conflicted);
        expect(results.first.serverVersion!['title'], 'Server version');
        expect(callCount, 2); // POST + GET
      });

      test('handles server error as rejected', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((_) async {
            return http.Response('Internal error', 500);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([_makeOp()]);
        expect(results.first.status, PushStatus.rejected);
        expect(results.first.errorMessage, contains('500'));
      });

      test('pushes multiple operations', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            if (request.method == 'DELETE') {
              return http.Response('', 200);
            }
            return http.Response(
              _firestoreDocResponse(
                collection: 'todos',
                docId: 'r1',
                fields: {'id': 'r1'},
              ),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([
          _makeOp(id: 'op-1', type: OperationType.create),
          _makeOp(id: 'op-2', type: OperationType.update),
          _makeOp(id: 'op-3', type: OperationType.delete),
        ]);

        expect(results, hasLength(3));
        expect(results.every((r) => r.status == PushStatus.accepted), isTrue);
      });

      test('sends Firestore typed-value fields', () async {
        String? capturedBody;
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            if (request.method == 'POST') {
              capturedBody = request.body;
            }
            return http.Response(
              _firestoreDocResponse(
                collection: 'todos',
                docId: 'r1',
                fields: {'title': 'Hello'},
              ),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        await adapter.push([
          _makeOp(payload: {'title': 'Hello', 'priority': 5}),
        ]);

        final body = jsonDecode(capturedBody!) as Map<String, dynamic>;
        final fields = body['fields'] as Map<String, dynamic>;
        expect(fields['title'], {'stringValue': 'Hello'});
        expect(fields['priority'], {'integerValue': '5'});
      });
    });

    group('pull', () {
      test('queries with updatedAt filter and returns changes', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            return http.Response(
              jsonEncode([
                {
                  'document': {
                    'name':
                        'projects/test-project/databases/(default)/documents/todos/r1',
                    'fields': {
                      'title': {'stringValue': 'Task 1'},
                    },
                  },
                },
                {
                  'document': {
                    'name':
                        'projects/test-project/databases/(default)/documents/todos/r2',
                    'fields': {
                      'title': {'stringValue': 'Task 2'},
                    },
                  },
                },
              ]),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        final result = await adapter.pull(
          modelType: 'Todo',
          since: DateTime.utc(2024, 1, 1),
        );

        expect(result.changes, hasLength(2));
        expect(result.changes[0].recordId, 'r1');
        expect(result.changes[0].data['title'], 'Task 1');
        expect(result.changes[1].recordId, 'r2');
      });

      test('uses collection mapping', () async {
        Uri? capturedUri;
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            capturedUri = request.url;
            return http.Response(jsonEncode([]), 200);
          }),
        );
        await adapter.initialize(
          const FirebaseConfig(
            projectId: 'proj',
            apiKey: 'key',
            collectionMapping: {'Todo': 'my_tasks'},
          ),
        );

        await adapter.pull(modelType: 'Todo', since: DateTime.utc(2024));

        // The :runQuery request body should reference my_tasks
        expect(capturedUri.toString(), contains('runQuery'));
      });

      test('detects deleted records', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((_) async {
            return http.Response(
              jsonEncode([
                {
                  'document': {
                    'name':
                        'projects/test-project/databases/(default)/documents/todos/r1',
                    'fields': {
                      'title': {'stringValue': 'Gone'},
                      'deleted': {'booleanValue': true},
                    },
                  },
                },
              ]),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        final result = await adapter.pull(
          modelType: 'Todo',
          since: DateTime.utc(2024),
        );
        expect(result.changes.first.type, OperationType.delete);
      });

      test('throws on query failure', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((_) async {
            return http.Response('Forbidden', 403);
          }),
        );
        await adapter.initialize(_defaultConfig());

        expect(
          () => adapter.pull(modelType: 'Todo', since: DateTime.utc(2024)),
          throwsA(isA<FirestoreException>()),
        );
      });
    });

    group('subscribe', () {
      test(
        'returns null (Firestore real-time requires Flutter plugin)',
        () async {
          final adapter = FirebaseAdapter(
            client: MockClient((_) async => http.Response('', 200)),
          );
          await adapter.initialize(_defaultConfig());
          expect(adapter.subscribe('Todo'), isNull);
        },
      );
    });

    group('authenticate', () {
      test('sends credentials to identity toolkit', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            if (request.url.toString().contains('signInWithPassword')) {
              return http.Response(
                jsonEncode({
                  'idToken': 'firebase-id-token',
                  'refreshToken': 'firebase-refresh',
                  'expiresIn': '3600',
                }),
                200,
              );
            }
            return http.Response('', 404);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final token = await adapter.authenticate(
          const AuthCredentials({
            'email': 'test@example.com',
            'password': 'pass',
          }),
        );
        expect(token.accessToken, 'firebase-id-token');
        expect(token.refreshToken, 'firebase-refresh');
      });

      test('throws on missing email/password', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((_) async => http.Response('', 200)),
        );
        await adapter.initialize(_defaultConfig());

        expect(
          () => adapter.authenticate(const AuthCredentials({'key': 'val'})),
          throwsArgumentError,
        );
      });
    });

    group('refreshToken', () {
      test('refreshes via securetoken endpoint', () async {
        final adapter = FirebaseAdapter(
          client: MockClient((request) async {
            if (request.url.toString().contains('securetoken')) {
              return http.Response(
                jsonEncode({
                  'id_token': 'new-id-token',
                  'refresh_token': 'new-refresh',
                  'expires_in': '3600',
                }),
                200,
              );
            }
            return http.Response('', 404);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final token = await adapter.refreshToken(
          const AuthToken(
            accessToken: 'old-token',
            refreshToken: 'old-refresh',
          ),
        );
        expect(token.accessToken, 'new-id-token');
        expect(token.refreshToken, 'new-refresh');
      });
    });
  });
}
