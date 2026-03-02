import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/conflict/strategies/server_wins.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

const _resolver = ServerWinsResolver();

SyncOperation _makeOp({Map<String, dynamic>? payload}) {
  return SyncOperation(
    modelType: 'Todo',
    recordId: 'r1',
    type: OperationType.update,
    payload: payload ?? {'title': 'Local'},
    changedFields: {'title'},
    hlc: const HybridLogicalClock(
      wallTime: 1000,
      logicalCounter: 0,
      nodeId: 'client',
    ),
  );
}

void main() {
  group('ServerWinsResolver', () {
    test('always returns server data', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server version'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData, equals({'title': 'Server version'}));
      expect(result.strategy, equals(ConflictStrategy.serverWins));
    });

    test('ignores HLC timestamps', () async {
      // Client has a much newer HLC, but server still wins.
      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server'},
        serverHlc: const HybridLogicalClock(
          wallTime: 500,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData, equals({'title': 'Server'}));
    });

    test('works with complex payloads', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(payload: {'title': 'L', 'count': 1}),
        serverData: {
          'title': 'Server',
          'count': 42,
          'nested': {'key': 'value'},
        },
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData!['title'], equals('Server'));
      expect(result.resolvedData!['count'], equals(42));
      expect(result.resolvedData!['nested'], equals({'key': 'value'}));
    });
  });
}
