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

RestConfig _defaultConfig() => const RestConfig(
  baseUrl: 'https://api.example.com',
  endpoints: {'Todo': RestEndpointConfig(path: '/api/todos')},
);

void main() {
  group('RestAdapter', () {
    group('initialize', () {
      test('accepts RestConfig', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response('', 200);
          }),
        );
        await adapter.initialize(_defaultConfig());
        expect(adapter.mapper, isNotNull);
      });

      test('rejects non-RestConfig', () {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response('', 200);
          }),
        );
        expect(
          () => adapter.initialize(const BackendConfig()),
          throwsArgumentError,
        );
      });

      test('throws StateError if push called before initialize', () {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response('', 200);
          }),
        );
        expect(() => adapter.push([_makeOp()]), throwsStateError);
      });
    });

    group('push', () {
      test('sends POST for create operations', () async {
        http.Request? captured;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            captured = request;
            return http.Response('{"id": "r1"}', 200);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([_makeOp()]);
        expect(results, hasLength(1));
        expect(results.first.status, PushStatus.accepted);
        expect(captured!.method, 'POST');
        expect(captured!.url.path, '/api/todos');
      });

      test('sends PATCH for update operations', () async {
        http.Request? captured;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            captured = request;
            return http.Response('{}', 200);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([
          _makeOp(type: OperationType.update),
        ]);
        expect(results.first.status, PushStatus.accepted);
        expect(captured!.method, 'PATCH');
        expect(captured!.url.path, '/api/todos/r1');
      });

      test('sends DELETE for delete operations', () async {
        http.Request? captured;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            captured = request;
            return http.Response('', 204);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([
          _makeOp(type: OperationType.delete),
        ]);
        expect(results.first.status, PushStatus.accepted);
        expect(captured!.method, 'DELETE');
        expect(captured!.url.path, '/api/todos/r1');
      });

      test('handles 409 conflict with server version', () async {
        final serverData = {'id': 'r1', 'title': 'Server version'};
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response(jsonEncode(serverData), 409);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([_makeOp()]);
        expect(results.first.status, PushStatus.conflicted);
        expect(results.first.serverVersion, serverData);
      });

      test('handles 429 rate limiting with retryAfter', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response('', 429, headers: {'retry-after': '30'});
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([_makeOp()]);
        expect(results.first.status, PushStatus.rejected);
        expect(results.first.retryAfter, const Duration(seconds: 30));
      });

      test('handles server error as rejected', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response('Internal error', 500);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([_makeOp()]);
        expect(results.first.status, PushStatus.rejected);
        expect(results.first.errorMessage, contains('500'));
      });

      test('pushes multiple operations sequentially', () async {
        final methods = <String>[];
        final adapter = RestAdapter(
          client: MockClient((request) async {
            methods.add(request.method);
            return http.Response('{}', 200);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([
          _makeOp(id: 'op-1', type: OperationType.create),
          _makeOp(id: 'op-2', recordId: 'r2', type: OperationType.update),
          _makeOp(id: 'op-3', type: OperationType.delete),
        ]);

        expect(results, hasLength(3));
        expect(results.every((r) => r.status == PushStatus.accepted), isTrue);
        expect(methods, ['POST', 'PATCH', 'DELETE']);
      });

      test('includes payload as JSON body', () async {
        String? bodyStr;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            bodyStr = request.body;
            return http.Response('{}', 200);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final payload = {'id': 'r1', 'title': 'Hello', 'completed': false};
        await adapter.push([_makeOp(payload: payload)]);

        final decoded = jsonDecode(bodyStr!) as Map<String, dynamic>;
        expect(decoded['title'], 'Hello');
        expect(decoded['completed'], false);
      });

      test('includes Authorization header when authenticated', () async {
        Map<String, String>? headers;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            headers = request.headers;
            if (request.url.path == '/auth/token') {
              return http.Response(
                jsonEncode({
                  'access_token': 'test-token-123',
                  'refresh_token': 'refresh-123',
                }),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        );
        await adapter.initialize(_defaultConfig());
        await adapter.authenticate(
          const AuthCredentials({'email': 'test', 'password': 'pass'}),
        );

        await adapter.push([_makeOp()]);
        expect(headers!['Authorization'], 'Bearer test-token-123');
      });

      test('handles network exception per operation', () async {
        var callCount = 0;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            callCount++;
            if (callCount == 2) {
              throw http.ClientException('Network error');
            }
            return http.Response('{}', 200);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final results = await adapter.push([
          _makeOp(id: 'op-1'),
          _makeOp(id: 'op-2', recordId: 'r2'),
          _makeOp(id: 'op-3', recordId: 'r3'),
        ]);

        expect(results[0].status, PushStatus.accepted);
        expect(results[1].status, PushStatus.rejected);
        expect(results[1].errorMessage, contains('Network error'));
        expect(results[2].status, PushStatus.accepted);
      });
    });

    group('pull', () {
      test('sends GET with modified_after query param', () async {
        Uri? capturedUri;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            capturedUri = request.url;
            return http.Response(
              jsonEncode({
                'data': [
                  {'id': 'r1', 'title': 'Task 1'},
                ],
                'server_timestamp': '2024-01-15T10:00:00Z',
                'has_more': false,
              }),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        final since = DateTime.utc(2024, 1, 1);
        final result = await adapter.pull(modelType: 'Todo', since: since);

        expect(
          capturedUri!.queryParameters['modified_after'],
          since.toIso8601String(),
        );
        expect(result.changes, hasLength(1));
        expect(result.changes.first.recordId, 'r1');
        expect(result.hasMore, isFalse);
      });

      test('includes limit param when specified', () async {
        Uri? capturedUri;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            capturedUri = request.url;
            return http.Response(jsonEncode({'data': <dynamic>[]}), 200);
          }),
        );
        await adapter.initialize(_defaultConfig());

        await adapter.pull(
          modelType: 'Todo',
          since: DateTime.utc(2024),
          limit: 10,
        );
        expect(capturedUri!.queryParameters['limit'], '10');
      });

      test('parses array response body', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response(
              jsonEncode([
                {'id': 'r1', 'title': 'A'},
                {'id': 'r2', 'title': 'B'},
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
        expect(result.changes, hasLength(2));
      });

      test('detects deleted records', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response(
              jsonEncode({
                'data': [
                  {'id': 'r1', 'title': 'A', 'deleted': true},
                ],
                'server_timestamp': '2024-01-15T10:00:00Z',
              }),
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

      test('throws RestException on non-200 response', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response('Not found', 404);
          }),
        );
        await adapter.initialize(_defaultConfig());

        expect(
          () => adapter.pull(modelType: 'Todo', since: DateTime.utc(2024)),
          throwsA(isA<RestException>()),
        );
      });

      test('handles hasMore pagination flag', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response(
              jsonEncode({
                'data': [
                  {'id': 'r1', 'title': 'A'},
                ],
                'server_timestamp': '2024-01-15T10:00:00Z',
                'has_more': true,
              }),
              200,
            );
          }),
        );
        await adapter.initialize(_defaultConfig());

        final result = await adapter.pull(
          modelType: 'Todo',
          since: DateTime.utc(2024),
        );
        expect(result.hasMore, isTrue);
      });
    });

    group('subscribe', () {
      test('returns null (REST has no real-time)', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async => http.Response('', 200)),
        );
        await adapter.initialize(_defaultConfig());
        expect(adapter.subscribe('Todo'), isNull);
      });
    });

    group('authenticate', () {
      test('sends credentials and returns token', () async {
        final adapter = RestAdapter(
          client: MockClient((request) async {
            if (request.url.path == '/auth/token') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              expect(body['email'], 'test@example.com');
              return http.Response(
                jsonEncode({
                  'access_token': 'tok-abc',
                  'refresh_token': 'ref-xyz',
                  'expires_at': '2025-12-31T00:00:00Z',
                }),
                200,
              );
            }
            return http.Response('', 404);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final token = await adapter.authenticate(
          const AuthCredentials({'email': 'test@example.com', 'password': 'p'}),
        );
        expect(token.accessToken, 'tok-abc');
        expect(token.refreshToken, 'ref-xyz');
        expect(token.expiresAt, DateTime.utc(2025, 12, 31));
      });

      test('throws RestException on auth failure', () async {
        final adapter = RestAdapter(
          client: MockClient((_) async {
            return http.Response('Unauthorized', 401);
          }),
        );
        await adapter.initialize(_defaultConfig());

        expect(
          () => adapter.authenticate(const AuthCredentials({'k': 'v'})),
          throwsA(isA<RestException>()),
        );
      });
    });

    group('refreshToken', () {
      test('sends refresh token and returns new token', () async {
        final adapter = RestAdapter(
          client: MockClient((request) async {
            if (request.url.path == '/auth/refresh') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              expect(body['refresh_token'], 'old-refresh');
              return http.Response(
                jsonEncode({
                  'access_token': 'new-tok',
                  'refresh_token': 'new-ref',
                }),
                200,
              );
            }
            return http.Response('', 404);
          }),
        );
        await adapter.initialize(_defaultConfig());

        final token = await adapter.refreshToken(
          const AuthToken(accessToken: 'expired', refreshToken: 'old-refresh'),
        );
        expect(token.accessToken, 'new-tok');
      });
    });

    group('custom endpoint config', () {
      test('uses custom create method (PUT)', () async {
        String? method;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            method = request.method;
            return http.Response('{}', 200);
          }),
        );
        await adapter.initialize(
          const RestConfig(
            baseUrl: 'https://api.example.com',
            endpoints: {
              'Todo': RestEndpointConfig(
                path: '/api/todos',
                createMethod: 'PUT',
              ),
            },
          ),
        );

        await adapter.push([_makeOp()]);
        expect(method, 'PUT');
      });
    });

    group('default endpoint mapping', () {
      test('auto-generates endpoint for unknown model type', () async {
        Uri? capturedUri;
        final adapter = RestAdapter(
          client: MockClient((request) async {
            capturedUri = request.url;
            return http.Response(jsonEncode({'data': <dynamic>[]}), 200);
          }),
        );
        await adapter.initialize(
          const RestConfig(baseUrl: 'https://api.example.com'),
        );

        await adapter.pull(modelType: 'User', since: DateTime.utc(2024));
        expect(capturedUri!.path, '/api/users');
      });
    });
  });
}
