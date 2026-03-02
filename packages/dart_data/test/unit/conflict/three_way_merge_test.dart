import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/conflict/strategies/three_way_merge.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

const _resolver = ThreeWayMergeResolver();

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
  group('ThreeWayMergeResolver', () {
    test('falls back to field-level merge when no base data', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Client'},
          changedFields: {'title'},
        ),
        serverData: {'title': 'Server', 'priority': 'high'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      // Falls back to fieldLevelMerge, which returns fieldLevelMerge strategy.
      expect(result.strategy, equals(ConflictStrategy.fieldLevelMerge));
    });

    test('non-overlapping diffs merge cleanly', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Updated locally'},
          changedFields: {'title'},
        ),
        serverData: {'title': 'Original', 'priority': 'high'},
        baseData: {'title': 'Original', 'priority': 'low'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData!['title'], equals('Updated locally'));
      expect(result.resolvedData!['priority'], equals('high'));
      expect(result.strategy, equals(ConflictStrategy.threeWayMerge));
    });

    test('overlapping scalar fields use LWW', () async {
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

    test('list fields use set union', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {
            'tags': ['a', 'b', 'c'],
          },
          changedFields: {'tags'},
        ),
        serverData: {
          'tags': ['a', 'b', 'd'],
        },
        baseData: {
          'tags': ['a', 'b'],
        },
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      final tags = result.resolvedData!['tags'] as List;
      // Base: [a, b], local added c, server added d.
      // Merge: [a, b, c, d].
      expect(tags, containsAll(['a', 'b', 'c', 'd']));
      expect(tags, hasLength(4));
    });

    test('nested map fields deep merge', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {
            'metadata': {'color': 'blue', 'size': 'large'},
          },
          changedFields: {'metadata'},
        ),
        serverData: {
          'metadata': {'color': 'red', 'weight': 10},
        },
        serverHlc: const HybridLogicalClock(
          wallTime: 3000,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        baseData: {
          'metadata': {'color': 'green'},
        },
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      final meta = result.resolvedData!['metadata'] as Map;
      // 'color': both changed from 'green'; LWW (server=3000 > client=2000)
      expect(meta['color'], equals('red'));
      // 'size': only local added
      expect(meta['size'], equals('large'));
      // 'weight': only server added
      expect(meta['weight'], equals(10));
    });

    test('handles fields removed by server', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Updated'},
          changedFields: {'title'},
        ),
        serverData: {'title': 'Original'},
        baseData: {'title': 'Original', 'oldField': 'will be removed'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      // Server removed 'oldField' (present in base, absent in server).
      // Local didn't touch it, so the removal should be respected.
      expect(result.resolvedData!.containsKey('oldField'), isFalse);
      expect(result.resolvedData!['title'], equals('Updated'));
    });

    test('list removal from one side is respected', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {
            'tags': ['a', 'c'],
          },
          changedFields: {'tags'},
        ),
        serverData: {
          'tags': ['a', 'b', 'd'],
        },
        baseData: {
          'tags': ['a', 'b', 'c'],
        },
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      final tags = result.resolvedData!['tags'] as List;
      // Base: [a, b, c]
      // Local removed b, kept a, c. Server removed c, added d, kept a, b.
      // Three-way: a stays (both have), b removed by local, c removed by server, d added by server
      expect(tags, contains('a'));
      expect(tags, isNot(contains('b'))); // local removed
      expect(tags, isNot(contains('c'))); // server removed
      expect(tags, contains('d')); // server added
    });

    test('description contains diff counts', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          payload: {'title': 'Updated', 'desc': 'New desc'},
          changedFields: {'title', 'desc'},
        ),
        serverData: {'title': 'Original', 'desc': 'Original', 'status': 'done'},
        baseData: {
          'title': 'Original',
          'desc': 'Original',
          'status': 'pending',
        },
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.description, contains('local diff'));
      expect(result.description, contains('server diff'));
    });
  });
}
