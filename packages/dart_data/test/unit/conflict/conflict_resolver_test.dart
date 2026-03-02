import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/conflict/strategies/client_wins.dart';
import 'package:dart_data/src/conflict/strategies/last_write_wins.dart';
import 'package:dart_data/src/conflict/strategies/server_wins.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

SyncOperation _makeOp({
  Map<String, dynamic>? payload,
  Set<String>? changedFields,
  HybridLogicalClock? hlc,
}) {
  return SyncOperation(
    modelType: 'Todo',
    recordId: 'r1',
    type: OperationType.update,
    payload: payload ?? {'title': 'Local'},
    changedFields: changedFields ?? {'title'},
    hlc:
        hlc ??
        const HybridLogicalClock(wallTime: 1000, logicalCounter: 0, nodeId: 'client'),
  );
}

void main() {
  group('ConflictContext', () {
    test('holds all required fields', () {
      final op = _makeOp();
      final ctx = ConflictContext(
        localOperation: op,
        serverData: {'title': 'Server'},
        modelType: 'Todo',
        recordId: 'r1',
      );
      expect(ctx.localOperation, equals(op));
      expect(ctx.serverData, equals({'title': 'Server'}));
      expect(ctx.modelType, equals('Todo'));
      expect(ctx.recordId, equals('r1'));
      expect(ctx.baseData, isNull);
      expect(ctx.serverHlc, isNull);
      expect(ctx.fieldStrategies, isEmpty);
    });

    test('supports optional fields', () {
      const serverHlc = HybridLogicalClock(
        wallTime: 2000,
        logicalCounter: 0,
        nodeId: 'server',
      );
      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server'},
        baseData: {'title': 'Base'},
        serverHlc: serverHlc,
        fieldStrategies: {'title': ConflictStrategy.serverWins},
        modelType: 'Todo',
        recordId: 'r1',
      );
      expect(ctx.baseData, equals({'title': 'Base'}));
      expect(ctx.serverHlc, equals(serverHlc));
      expect(ctx.fieldStrategies['title'], equals(ConflictStrategy.serverWins));
    });
  });

  group('ConflictResult', () {
    test('resolved constructor sets correct fields', () {
      const result = ConflictResult.resolved(
        data: {'title': 'Merged'},
        strategy: ConflictStrategy.lastWriteWins,
        description: 'test',
      );
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData, equals({'title': 'Merged'}));
      expect(result.strategy, equals(ConflictStrategy.lastWriteWins));
      expect(result.description, equals('test'));
    });

    test('unresolved constructor sets correct fields', () {
      const result = ConflictResult.unresolved(
        strategy: ConflictStrategy.manual,
        description: 'User did not resolve',
      );
      expect(result.outcome, equals(ConflictOutcome.unresolved));
      expect(result.resolvedData, isNull);
      expect(result.strategy, equals(ConflictStrategy.manual));
    });
  });

  group('ConflictResolverFactory', () {
    test('registers and retrieves resolvers', () {
      final factory = ConflictResolverFactory();
      factory.register(
        ConflictStrategy.lastWriteWins,
        const LastWriteWinsResolver(),
      );
      factory.register(ConflictStrategy.serverWins, const ServerWinsResolver());

      expect(factory.hasResolver(ConflictStrategy.lastWriteWins), isTrue);
      expect(
        factory.getResolver(ConflictStrategy.lastWriteWins),
        isA<LastWriteWinsResolver>(),
      );
    });

    test('throws StateError for unregistered strategy', () {
      final factory = ConflictResolverFactory();
      expect(
        () => factory.getResolver(ConflictStrategy.manual),
        throwsA(isA<StateError>()),
      );
    });

    test('reports registered strategies', () {
      final factory = ConflictResolverFactory();
      factory.register(ConflictStrategy.clientWins, const ClientWinsResolver());
      factory.register(ConflictStrategy.serverWins, const ServerWinsResolver());

      expect(
        factory.registeredStrategies,
        contains(ConflictStrategy.clientWins),
      );
      expect(
        factory.registeredStrategies,
        contains(ConflictStrategy.serverWins),
      );
      expect(factory.registeredStrategies, hasLength(2));
    });
  });
}
