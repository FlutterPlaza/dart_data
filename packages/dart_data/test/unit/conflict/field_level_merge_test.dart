import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/conflict/strategies/field_level_merge.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

const _resolver = FieldLevelMergeResolver();

SyncOperation _makeOp({
  Map<String, dynamic>? payload,
  Set<String>? changedFields,
  HybridLogicalClock? hlc,
}) {
  final p = payload ?? {'title': 'Local'};
  return SyncOperation(
    modelType: 'Todo',
    recordId: 'r1',
    type: OperationType.update,
    payload: p,
    changedFields: changedFields ?? p.keys.toSet(),
    hlc:
        hlc ??
        const HybridLogicalClock(
          wallTime: 2000,
          logicalCounter: 0,
          nodeId: 'client',
        ),
  );
}

void main() {
  group('FieldLevelMergeResolver', () {
    test('non-overlapping changes merge cleanly', () async {
      // Client changed 'title', server changed 'priority'.
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Updated title'},
          changedFields: {'title'},
        ),
        serverData: {'title': 'Original', 'priority': 'high'},
        baseData: {'title': 'Original', 'priority': 'low'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData!['title'], equals('Updated title'));
      expect(result.resolvedData!['priority'], equals('high'));
    });

    test('only-client fields are kept when no base data', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client title'},
          changedFields: {'title'},
        ),
        serverData: {'priority': 'high', 'title': 'Server title'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      // Without base data, all server fields are treated as changed.
      // 'title' is in both → LWW fallback.
      expect(result.outcome, equals(ConflictOutcome.resolved));
    });

    test('server-only changes are preserved', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
        ),
        serverData: {'title': 'Original', 'status': 'done'},
        baseData: {'title': 'Original', 'status': 'pending'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData!['title'], equals('Client'));
      expect(result.resolvedData!['status'], equals('done'));
    });

    test('both changed same field: LWW fallback (client newer)', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
          hlc: const HybridLogicalClock(
            wallTime: 3000,
            logicalCounter: 0,
            nodeId: 'client',
          ),
        ),
        serverData: {'title': 'Server'},
        serverHlc: const HybridLogicalClock(
          wallTime: 2000,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        baseData: {'title': 'Original'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData!['title'], equals('Client'));
    });

    test('both changed same field: LWW fallback (server newer)', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
          hlc: const HybridLogicalClock(
            wallTime: 1000,
            logicalCounter: 0,
            nodeId: 'client',
          ),
        ),
        serverData: {'title': 'Server'},
        serverHlc: const HybridLogicalClock(
          wallTime: 2000,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        baseData: {'title': 'Original'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData!['title'], equals('Server'));
    });

    test('per-field strategy override: clientWins', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
        ),
        serverData: {'title': 'Server'},
        baseData: {'title': 'Original'},
        fieldStrategies: {'title': ConflictStrategy.clientWins},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData!['title'], equals('Client'));
    });

    test('per-field strategy override: serverWins', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
          hlc: const HybridLogicalClock(
            wallTime: 9999,
            logicalCounter: 0,
            nodeId: 'client',
          ),
        ),
        serverData: {'title': 'Server'},
        serverHlc: const HybridLogicalClock(
          wallTime: 1,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        baseData: {'title': 'Original'},
        fieldStrategies: {'title': ConflictStrategy.serverWins},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      // Despite client having a much newer HLC, serverWins override takes effect.
      expect(result.resolvedData!['title'], equals('Server'));
    });

    test('multiple fields with mixed strategies', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client title', 'description': 'Client desc'},
          changedFields: {'title', 'description'},
          hlc: const HybridLogicalClock(
            wallTime: 3000,
            logicalCounter: 0,
            nodeId: 'client',
          ),
        ),
        serverData: {
          'title': 'Server title',
          'description': 'Server desc',
          'status': 'done',
        },
        serverHlc: const HybridLogicalClock(
          wallTime: 2000,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        baseData: {
          'title': 'Base',
          'description': 'Base desc',
          'status': 'todo',
        },
        fieldStrategies: {'title': ConflictStrategy.serverWins},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      // title: serverWins override
      expect(result.resolvedData!['title'], equals('Server title'));
      // description: both changed, LWW (client newer)
      expect(result.resolvedData!['description'], equals('Client desc'));
      // status: server-only change
      expect(result.resolvedData!['status'], equals('done'));
    });

    test('both changed same field, no server HLC: client wins', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
        ),
        serverData: {'title': 'Server'},
        baseData: {'title': 'Original'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData!['title'], equals('Client'));
    });

    test('strategy is fieldLevelMerge', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
        ),
        serverData: {'priority': 'high'},
        baseData: {'priority': 'low'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.strategy, equals(ConflictStrategy.fieldLevelMerge));
    });

    test('preserves unchanged server fields not in local changes', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Updated'},
          changedFields: {'title'},
        ),
        serverData: {
          'title': 'Original',
          'status': 'open',
          'createdAt': '2025-01-01',
        },
        baseData: {
          'title': 'Original',
          'status': 'open',
          'createdAt': '2025-01-01',
        },
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData!['title'], equals('Updated'));
      expect(result.resolvedData!['status'], equals('open'));
      expect(result.resolvedData!['createdAt'], equals('2025-01-01'));
    });

    test('handles empty changed fields', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(payload: {}, changedFields: <String>{}),
        serverData: {'title': 'Server'},
        baseData: {'title': 'Original'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData, equals({'title': 'Server'}));
    });

    test('handles fields removed by server', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
        ),
        serverData: {'title': 'Server'},
        baseData: {'title': 'Original', 'deprecated_field': 'old_value'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      // Server removed 'deprecated_field', we should respect that.
      expect(result.resolvedData!.containsKey('deprecated_field'), isFalse);
    });

    test('description contains field counts', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client', 'desc': 'Updated'},
          changedFields: {'title', 'desc'},
        ),
        serverData: {'title': 'Server', 'status': 'done'},
        baseData: {'title': 'Original', 'status': 'pending'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.description, contains('2 local field(s)'));
    });
  });
}
