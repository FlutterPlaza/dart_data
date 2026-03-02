import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/conflict/strategies/last_write_wins.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

const _resolver = LastWriteWinsResolver();

SyncOperation _makeOp({
  Map<String, dynamic>? payload,
  HybridLogicalClock? hlc,
}) {
  return SyncOperation(
    modelType: 'Todo',
    recordId: 'r1',
    type: OperationType.update,
    payload: payload ?? {'title': 'Local'},
    changedFields: {'title'},
    hlc:
        hlc ??
        const HybridLogicalClock(
          wallTime: 1000,
          logicalCounter: 0,
          nodeId: 'client',
        ),
  );
}

void main() {
  group('LastWriteWinsResolver', () {
    test('client wins when local HLC is newer', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          hlc: const HybridLogicalClock(
            wallTime: 2000,
            logicalCounter: 0,
            nodeId: 'client',
          ),
        ),
        serverData: {'title': 'Server'},
        serverHlc: const HybridLogicalClock(
          wallTime: 1000,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData, equals({'title': 'Local'}));
      expect(result.strategy, equals(ConflictStrategy.lastWriteWins));
    });

    test('server wins when server HLC is newer', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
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
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData, equals({'title': 'Server'}));
    });

    test('uses logical counter for tiebreak when wallTime matches', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(
          hlc: const HybridLogicalClock(
            wallTime: 1000,
            logicalCounter: 5,
            nodeId: 'client',
          ),
        ),
        serverData: {'title': 'Server'},
        serverHlc: const HybridLogicalClock(
          wallTime: 1000,
          logicalCounter: 3,
          nodeId: 'server',
        ),
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData, equals({'title': 'Local'}));
    });

    test(
      'uses nodeId for deterministic tiebreak when HLC components match',
      () async {
        // 'server' > 'client' lexicographically, so server wins.
        final ctx = ConflictContext(
          localOperation: _makeOp(
            hlc: const HybridLogicalClock(
              wallTime: 1000,
              logicalCounter: 0,
              nodeId: 'client',
            ),
          ),
          serverData: {'title': 'Server'},
          serverHlc: const HybridLogicalClock(
            wallTime: 1000,
            logicalCounter: 0,
            nodeId: 'server',
          ),
          modelType: 'Todo',
          recordId: 'r1',
        );

        final result = await _resolver.resolve(ctx);
        // 'client' < 'server', so local HLC < server HLC, server wins.
        expect(result.resolvedData, equals({'title': 'Server'}));
      },
    );

    test('client wins when no server HLC is available', () async {
      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData, equals({'title': 'Local'}));
      expect(result.description, contains('no server HLC'));
    });

    test('server wins on identical HLC (exact equality)', () async {
      final hlc = const HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'same',
      );
      final ctx = ConflictContext(
        localOperation: _makeOp(hlc: hlc),
        serverData: {'title': 'Server'},
        serverHlc: hlc,
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await _resolver.resolve(ctx);
      expect(result.resolvedData, equals({'title': 'Server'}));
      expect(result.description, contains('identical HLC'));
    });

    test('always returns resolved outcome', () async {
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
      expect(result.outcome, equals(ConflictOutcome.resolved));
    });
  });
}
