import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/conflict/strategies/client_wins.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

const _resolver = ClientWinsResolver();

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
  group('ClientWinsResolver', () {
    test('always returns client data', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server version'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData, equals({'title': 'Local'}));
      expect(result.strategy, equals(ConflictStrategy.clientWins));
    });

    test('ignores HLC timestamps', () async {
      // Server has a much newer HLC, but client still wins.
      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server'},
        serverHlc: const HybridLogicalClock(
          wallTime: 9999,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData, equals({'title': 'Local'}));
    });

    test('works with complex payloads', () async {
      final localPayload = {
        'title': 'Local title',
        'count': 7,
        'tags': ['a', 'b'],
      };
      final ctx = ConflictContext(
        localOperation: _makeOp(payload: localPayload),
        serverData: {'title': 'Server', 'count': 99},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData, equals(localPayload));
    });
  });
}
