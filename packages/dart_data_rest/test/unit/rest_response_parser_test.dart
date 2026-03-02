import 'dart:convert';

import 'package:dart_data/dart_data.dart';
import 'package:dart_data_rest/src/rest_response_parser.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

void main() {
  final parser = RestResponseParser();

  group('RestResponseParser', () {
    group('parsePushResponse', () {
      test('200 → accepted', () {
        final result = parser.parsePushResponse(
          http.Response('{}', 200),
          'op-1',
        );
        expect(result.status, PushStatus.accepted);
        expect(result.operationId, 'op-1');
      });

      test('201 → accepted', () {
        final result = parser.parsePushResponse(
          http.Response('{}', 201),
          'op-1',
        );
        expect(result.status, PushStatus.accepted);
      });

      test('409 → conflicted with server version', () {
        final serverData = {'id': 'r1', 'version': 5};
        final result = parser.parsePushResponse(
          http.Response(jsonEncode(serverData), 409),
          'op-1',
        );
        expect(result.status, PushStatus.conflicted);
        expect(result.serverVersion, serverData);
      });

      test('429 → rejected with retryAfter from header', () {
        final result = parser.parsePushResponse(
          http.Response('', 429, headers: {'retry-after': '120'}),
          'op-1',
        );
        expect(result.status, PushStatus.rejected);
        expect(result.retryAfter, const Duration(seconds: 120));
      });

      test('500 → rejected with error message', () {
        final result = parser.parsePushResponse(
          http.Response('Server Error', 500),
          'op-1',
        );
        expect(result.status, PushStatus.rejected);
        expect(result.errorMessage, contains('500'));
      });
    });

    group('parsePullResponse', () {
      test('parses object response with data array', () {
        final result = parser.parsePullResponse(
          http.Response(
            jsonEncode({
              'data': [
                {'id': 'r1', 'title': 'A'},
                {'id': 'r2', 'title': 'B'},
              ],
              'server_timestamp': '2024-06-01T00:00:00Z',
              'has_more': false,
            }),
            200,
          ),
          'Todo',
        );
        expect(result.changes, hasLength(2));
        expect(result.changes.first.modelType, 'Todo');
        expect(result.hasMore, isFalse);
      });

      test('parses plain array response', () {
        final result = parser.parsePullResponse(
          http.Response(
            jsonEncode([
              {'id': 'r1'},
            ]),
            200,
          ),
          'Todo',
        );
        expect(result.changes, hasLength(1));
        expect(result.hasMore, isFalse);
      });

      test('throws RestException on non-200', () {
        expect(
          () =>
              parser.parsePullResponse(http.Response('Not found', 404), 'Todo'),
          throwsA(isA<RestException>()),
        );
      });

      test('marks deleted records correctly', () {
        final result = parser.parsePullResponse(
          http.Response(
            jsonEncode({
              'data': [
                {'id': 'r1', 'deleted': true},
              ],
              'server_timestamp': '2024-06-01T00:00:00Z',
            }),
            200,
          ),
          'Todo',
        );
        expect(result.changes.first.type, OperationType.delete);
      });
    });
  });
}
