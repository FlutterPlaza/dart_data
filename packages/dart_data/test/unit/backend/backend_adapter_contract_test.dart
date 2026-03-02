import 'package:dart_data/src/backend/backend_adapter.dart';
import 'package:dart_data/src/backend/sync_protocol.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

void main() {
  group('PushResult', () {
    test('creates accepted result', () {
      const result = PushResult(
        operationId: 'op-1',
        status: PushStatus.accepted,
      );

      expect(result.operationId, 'op-1');
      expect(result.status, PushStatus.accepted);
      expect(result.serverVersion, isNull);
      expect(result.errorMessage, isNull);
      expect(result.retryAfter, isNull);
    });

    test('creates conflicted result with server version', () {
      const result = PushResult(
        operationId: 'op-2',
        status: PushStatus.conflicted,
        serverVersion: {'name': 'Server Name', 'version': 5},
      );

      expect(result.operationId, 'op-2');
      expect(result.status, PushStatus.conflicted);
      expect(result.serverVersion, {'name': 'Server Name', 'version': 5});
    });

    test('creates rejected result with error', () {
      const result = PushResult(
        operationId: 'op-3',
        status: PushStatus.rejected,
        errorMessage: 'Validation failed: name is required',
        retryAfter: Duration(seconds: 30),
      );

      expect(result.operationId, 'op-3');
      expect(result.status, PushStatus.rejected);
      expect(result.errorMessage, 'Validation failed: name is required');
      expect(result.retryAfter, const Duration(seconds: 30));
    });
  });

  group('PullResult', () {
    test('creates with changes', () {
      final serverTime = DateTime.utc(2024, 1, 1);
      final result = PullResult(
        changes: [
          RemoteChange(
            modelType: 'User',
            recordId: 'user-1',
            type: OperationType.create,
            data: const {'name': 'Alice'},
            serverTimestamp: serverTime,
          ),
        ],
        serverTimestamp: serverTime,
      );

      expect(result.changes.length, 1);
      expect(result.changes.first.modelType, 'User');
      expect(result.serverTimestamp, serverTime);
    });

    test('hasMore defaults to false', () {
      final result = PullResult(
        changes: const [],
        serverTimestamp: DateTime.utc(2024, 1, 1),
      );

      expect(result.hasMore, isFalse);
    });
  });

  group('RemoteChange', () {
    test('creates with all fields', () {
      final serverTime = DateTime.utc(2024, 6, 15);
      final change = RemoteChange(
        modelType: 'Task',
        recordId: 'task-42',
        type: OperationType.update,
        data: const {'title': 'Updated Task', 'done': true},
        serverTimestamp: serverTime,
        changedFields: const {'title', 'done'},
      );

      expect(change.modelType, 'Task');
      expect(change.recordId, 'task-42');
      expect(change.type, OperationType.update);
      expect(change.data, {'title': 'Updated Task', 'done': true});
      expect(change.serverTimestamp, serverTime);
      expect(change.changedFields, {'title', 'done'});
    });

    test('changedFields defaults to empty', () {
      final change = RemoteChange(
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        data: const {'name': 'Alice'},
        serverTimestamp: DateTime.utc(2024, 1, 1),
      );

      expect(change.changedFields, isEmpty);
    });
  });

  group('SyncProtocol', () {
    test('defaults are sensible', () {
      const protocol = SyncProtocol();

      expect(protocol.maxBatchSize, 50);
      expect(protocol.maxRetries, 5);
      expect(protocol.initialRetryDelay, const Duration(seconds: 1));
      expect(protocol.retryBackoffMultiplier, 2.0);
      expect(protocol.maxRetryDelay, const Duration(minutes: 5));
    });

    test('getRetryDelay with 0 retries returns initial delay', () {
      const protocol = SyncProtocol();

      expect(protocol.getRetryDelay(0), const Duration(seconds: 1));
    });

    test('getRetryDelay applies exponential backoff', () {
      const protocol = SyncProtocol(
        initialRetryDelay: Duration(seconds: 1),
        retryBackoffMultiplier: 2.0,
      );

      // 0 retries: 1s (initial)
      expect(protocol.getRetryDelay(0), const Duration(seconds: 1));
      // 1 retry: 1s * 2.0 = 2s
      expect(protocol.getRetryDelay(1), const Duration(seconds: 2));
      // 2 retries: 1s * 2.0 * 2.0 = 4s
      expect(protocol.getRetryDelay(2), const Duration(seconds: 4));
      // 3 retries: 1s * 2.0 * 2.0 * 2.0 = 8s
      expect(protocol.getRetryDelay(3), const Duration(seconds: 8));
    });

    test('getRetryDelay caps at maxRetryDelay', () {
      const protocol = SyncProtocol(
        initialRetryDelay: Duration(seconds: 1),
        retryBackoffMultiplier: 10.0,
        maxRetryDelay: Duration(seconds: 30),
      );

      // 0 retries: 1s
      expect(protocol.getRetryDelay(0), const Duration(seconds: 1));
      // 1 retry: 1s * 10 = 10s
      expect(protocol.getRetryDelay(1), const Duration(seconds: 10));
      // 2 retries: would be 100s, capped at 30s
      expect(protocol.getRetryDelay(2), const Duration(seconds: 30));
      // 3 retries: would be 1000s, capped at 30s
      expect(protocol.getRetryDelay(3), const Duration(seconds: 30));
    });

    test('custom config works', () {
      const protocol = SyncProtocol(
        maxBatchSize: 100,
        maxRetries: 10,
        initialRetryDelay: Duration(milliseconds: 500),
        retryBackoffMultiplier: 1.5,
        maxRetryDelay: Duration(minutes: 10),
      );

      expect(protocol.maxBatchSize, 100);
      expect(protocol.maxRetries, 10);
      expect(protocol.initialRetryDelay, const Duration(milliseconds: 500));
      expect(protocol.retryBackoffMultiplier, 1.5);
      expect(protocol.maxRetryDelay, const Duration(minutes: 10));
    });
  });

  group('AuthToken', () {
    test('isExpired returns false when not expired', () {
      final token = AuthToken(
        accessToken: 'abc123',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      );

      expect(token.isExpired, isFalse);
    });

    test('isExpired returns true when expired', () {
      final token = AuthToken(
        accessToken: 'abc123',
        expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
      );

      expect(token.isExpired, isTrue);
    });

    test('isExpired returns false when no expiry', () {
      const token = AuthToken(accessToken: 'abc123');

      expect(token.isExpired, isFalse);
    });
  });
}
