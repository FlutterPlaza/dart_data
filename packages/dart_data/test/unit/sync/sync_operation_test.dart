import 'dart:convert';

import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

void main() {
  group('SyncOperation', () {
    late HybridLogicalClock hlc;

    setUp(() {
      hlc = const HybridLogicalClock(
        wallTime: 1700000000000,
        logicalCounter: 0,
        nodeId: 'test-node',
      );
    });

    test('creates with required fields', () {
      final op = SyncOperation(
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {'name': 'Alice'},
        hlc: hlc,
      );

      expect(op.modelType, 'User');
      expect(op.recordId, 'user-1');
      expect(op.type, OperationType.create);
      expect(op.payload, {'name': 'Alice'});
      expect(op.hlc, hlc);
    });

    test('auto-generates UUID id', () {
      final op1 = SyncOperation(
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {},
        hlc: hlc,
      );
      final op2 = SyncOperation(
        modelType: 'User',
        recordId: 'user-2',
        type: OperationType.create,
        payload: {},
        hlc: hlc,
      );

      expect(op1.id, isNotEmpty);
      expect(op2.id, isNotEmpty);
      expect(op1.id, isNot(equals(op2.id)));
    });

    test('defaults to pending status', () {
      final op = SyncOperation(
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {},
        hlc: hlc,
      );

      expect(op.status, SyncOpStatus.pending);
    });

    test('defaults to retryCount 0', () {
      final op = SyncOperation(
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {},
        hlc: hlc,
      );

      expect(op.retryCount, 0);
    });

    test('defaults localTimestamp to now', () {
      final before = DateTime.now().toUtc();
      final op = SyncOperation(
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {},
        hlc: hlc,
      );
      final after = DateTime.now().toUtc();

      expect(
        op.localTimestamp.isAfter(before) ||
            op.localTimestamp.isAtSameMomentAs(before),
        isTrue,
      );
      expect(
        op.localTimestamp.isBefore(after) ||
            op.localTimestamp.isAtSameMomentAs(after),
        isTrue,
      );
    });

    test('copyWith creates modified copy', () {
      final op = SyncOperation(
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {'name': 'Alice'},
        hlc: hlc,
      );

      final modified = op.copyWith(
        status: SyncOpStatus.inFlight,
        retryCount: 1,
      );

      expect(modified.status, SyncOpStatus.inFlight);
      expect(modified.retryCount, 1);
      expect(modified.id, op.id);
      expect(modified.modelType, op.modelType);
    });

    test('copyWith preserves unmodified fields', () {
      final op = SyncOperation(
        id: 'fixed-id',
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.update,
        payload: {'name': 'Bob'},
        changedFields: {'name'},
        hlc: hlc,
        retryCount: 2,
        status: SyncOpStatus.failed,
        sequenceNumber: 5,
        transactionId: 'tx-1',
        errorMessage: 'timeout',
      );

      final copy = op.copyWith(status: SyncOpStatus.pending);

      expect(copy.id, 'fixed-id');
      expect(copy.modelType, 'User');
      expect(copy.recordId, 'user-1');
      expect(copy.type, OperationType.update);
      expect(copy.payload, {'name': 'Bob'});
      expect(copy.changedFields, {'name'});
      expect(copy.hlc, hlc);
      expect(copy.retryCount, 2);
      expect(copy.status, SyncOpStatus.pending);
      expect(copy.sequenceNumber, 5);
      expect(copy.transactionId, 'tx-1');
      expect(copy.errorMessage, 'timeout');
    });

    test('toMap serializes all fields', () {
      final timestamp = DateTime.utc(2024, 1, 1);
      final nextRetry = DateTime.utc(2024, 1, 2);
      final op = SyncOperation(
        id: 'op-1',
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.update,
        payload: {'name': 'Alice', 'age': 30},
        changedFields: {'name', 'age'},
        localTimestamp: timestamp,
        hlc: hlc,
        retryCount: 1,
        status: SyncOpStatus.failed,
        sequenceNumber: 3,
        transactionId: 'tx-1',
        nextRetryAt: nextRetry,
        errorMessage: 'connection failed',
      );

      final map = op.toMap();

      expect(map['id'], 'op-1');
      expect(map['model_type'], 'User');
      expect(map['record_id'], 'user-1');
      expect(map['type'], OperationType.update.index);
      expect(jsonDecode(map['payload'] as String), {
        'name': 'Alice',
        'age': 30,
      });
      expect((jsonDecode(map['changed_fields'] as String) as List).toSet(), {
        'name',
        'age',
      });
      expect(map['local_timestamp'], timestamp.millisecondsSinceEpoch);
      expect(map['hlc'], hlc.serialize());
      expect(map['retry_count'], 1);
      expect(map['status'], SyncOpStatus.failed.index);
      expect(map['sequence_number'], 3);
      expect(map['transaction_id'], 'tx-1');
      expect(map['next_retry_at'], nextRetry.millisecondsSinceEpoch);
      expect(map['error_message'], 'connection failed');
    });

    test('fromMap deserializes correctly', () {
      final map = {
        'id': 'op-1',
        'model_type': 'User',
        'record_id': 'user-1',
        'type': OperationType.create.index,
        'payload': jsonEncode({'name': 'Alice'}),
        'changed_fields': jsonEncode(['name']),
        'local_timestamp': 1700000000000,
        'hlc': hlc.serialize(),
        'retry_count': 0,
        'status': SyncOpStatus.pending.index,
        'sequence_number': 1,
        'transaction_id': null,
        'next_retry_at': null,
        'error_message': null,
      };

      final op = SyncOperation.fromMap(map);

      expect(op.id, 'op-1');
      expect(op.modelType, 'User');
      expect(op.recordId, 'user-1');
      expect(op.type, OperationType.create);
      expect(op.payload, {'name': 'Alice'});
      expect(op.changedFields, {'name'});
      expect(op.localTimestamp.millisecondsSinceEpoch, 1700000000000);
      expect(op.hlc.wallTime, hlc.wallTime);
      expect(op.hlc.logicalCounter, hlc.logicalCounter);
      expect(op.hlc.nodeId, hlc.nodeId);
      expect(op.retryCount, 0);
      expect(op.status, SyncOpStatus.pending);
      expect(op.sequenceNumber, 1);
      expect(op.transactionId, isNull);
      expect(op.nextRetryAt, isNull);
      expect(op.errorMessage, isNull);
    });

    test('roundtrip toMap/fromMap preserves data', () {
      final timestamp = DateTime.utc(2024, 6, 15, 12, 30);
      final nextRetry = DateTime.utc(2024, 6, 15, 12, 35);
      final original = SyncOperation(
        id: 'roundtrip-id',
        modelType: 'Task',
        recordId: 'task-42',
        type: OperationType.delete,
        payload: {'deleted': true, 'reason': 'user request'},
        changedFields: {'deleted'},
        localTimestamp: timestamp,
        hlc: hlc,
        retryCount: 3,
        status: SyncOpStatus.conflicted,
        sequenceNumber: 10,
        transactionId: 'batch-1',
        nextRetryAt: nextRetry,
        errorMessage: 'conflict detected',
      );

      final restored = SyncOperation.fromMap(original.toMap());

      expect(restored.id, original.id);
      expect(restored.modelType, original.modelType);
      expect(restored.recordId, original.recordId);
      expect(restored.type, original.type);
      expect(restored.payload, original.payload);
      expect(restored.changedFields, original.changedFields);
      expect(
        restored.localTimestamp.millisecondsSinceEpoch,
        original.localTimestamp.millisecondsSinceEpoch,
      );
      expect(restored.hlc, original.hlc);
      expect(restored.retryCount, original.retryCount);
      expect(restored.status, original.status);
      expect(restored.sequenceNumber, original.sequenceNumber);
      expect(restored.transactionId, original.transactionId);
      expect(
        restored.nextRetryAt?.millisecondsSinceEpoch,
        original.nextRetryAt?.millisecondsSinceEpoch,
      );
      expect(restored.errorMessage, original.errorMessage);
    });

    test('equality based on id', () {
      final op1 = SyncOperation(
        id: 'same-id',
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {'name': 'Alice'},
        hlc: hlc,
      );
      final op2 = SyncOperation(
        id: 'same-id',
        modelType: 'Task',
        recordId: 'task-1',
        type: OperationType.delete,
        payload: {'name': 'Bob'},
        hlc: hlc,
      );
      final op3 = SyncOperation(
        id: 'different-id',
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {'name': 'Alice'},
        hlc: hlc,
      );

      expect(op1, equals(op2));
      expect(op1, isNot(equals(op3)));
    });

    test('hashCode based on id', () {
      final op1 = SyncOperation(
        id: 'same-id',
        modelType: 'User',
        recordId: 'user-1',
        type: OperationType.create,
        payload: {},
        hlc: hlc,
      );
      final op2 = SyncOperation(
        id: 'same-id',
        modelType: 'Task',
        recordId: 'task-1',
        type: OperationType.delete,
        payload: {},
        hlc: hlc,
      );

      expect(op1.hashCode, equals(op2.hashCode));
    });
  });

  group('OperationType', () {
    test('has create, update, delete values', () {
      expect(
        OperationType.values,
        containsAll([
          OperationType.create,
          OperationType.update,
          OperationType.delete,
        ]),
      );
      expect(OperationType.values.length, 3);
    });
  });

  group('SyncOpStatus', () {
    test('has all expected values', () {
      expect(
        SyncOpStatus.values,
        containsAll([
          SyncOpStatus.pending,
          SyncOpStatus.inFlight,
          SyncOpStatus.synced,
          SyncOpStatus.failed,
          SyncOpStatus.conflicted,
          SyncOpStatus.deadLetter,
        ]),
      );
      expect(SyncOpStatus.values.length, 6);
    });
  });
}
