import 'dart:async';

import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/conflict/strategies/manual.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:dart_data/src/sync/clock.dart';
import 'package:dart_data/src/sync/sync_operation.dart';
import 'package:test/test.dart';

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
          wallTime: 2000,
          logicalCounter: 0,
          nodeId: 'client',
        ),
  );
}

void main() {
  group('ManualResolver', () {
    test('delegates to callback and returns result', () async {
      final resolver = ManualResolver(
        callback: (ctx) async {
          return const ConflictResult.resolved(
            data: {'title': 'User chose this'},
            strategy: ConflictStrategy.manual,
            description: 'Manually resolved',
          );
        },
      );

      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData, equals({'title': 'User chose this'}));
      expect(result.strategy, equals(ConflictStrategy.manual));
    });

    test('returns unresolved when callback returns null', () async {
      final resolver = ManualResolver(callback: (ctx) async => null);

      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.unresolved));
      expect(result.resolvedData, isNull);
      expect(result.description, contains('null'));
    });

    test('falls back to LWW on timeout', () async {
      final resolver = ManualResolver(
        callback: (ctx) async {
          // Simulate a long-running operation.
          await Future<void>.delayed(const Duration(seconds: 5));
          return const ConflictResult.resolved(
            data: {'title': 'Too late'},
            strategy: ConflictStrategy.manual,
          );
        },
        timeout: const Duration(milliseconds: 100),
      );

      final ctx = ConflictContext(
        localOperation: _makeOp(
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
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      // LWW: client (3000) > server (2000), so client wins.
      expect(result.resolvedData, equals({'title': 'Local'}));
      expect(result.strategy, equals(ConflictStrategy.manual));
      expect(result.description, contains('timed out'));
    });

    test('LWW fallback on timeout picks server when server is newer', () async {
      final resolver = ManualResolver(
        callback: (ctx) async {
          await Future<void>.delayed(const Duration(seconds: 5));
          return null;
        },
        timeout: const Duration(milliseconds: 100),
      );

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
          wallTime: 3000,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await resolver.resolve(ctx);
      expect(result.resolvedData, equals({'title': 'Server'}));
    });

    test('callback receives correct context', () async {
      ConflictContext? receivedContext;
      final resolver = ManualResolver(
        callback: (ctx) async {
          receivedContext = ctx;
          return ConflictResult.resolved(
            data: ctx.localOperation.payload,
            strategy: ConflictStrategy.manual,
          );
        },
      );

      final op = _makeOp(payload: {'title': 'Test'});
      final ctx = ConflictContext(
        localOperation: op,
        serverData: {'title': 'Server'},
        baseData: {'title': 'Base'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      await resolver.resolve(ctx);
      expect(receivedContext, isNotNull);
      expect(receivedContext!.modelType, equals('Todo'));
      expect(receivedContext!.recordId, equals('r1'));
      expect(receivedContext!.baseData, equals({'title': 'Base'}));
    });

    test('callback can choose server data', () async {
      final resolver = ManualResolver(
        callback: (ctx) async {
          return ConflictResult.resolved(
            data: ctx.serverData,
            strategy: ConflictStrategy.manual,
            description: 'User picked server',
          );
        },
      );

      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server preferred'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await resolver.resolve(ctx);
      expect(result.resolvedData, equals({'title': 'Server preferred'}));
    });

    test('callback can merge data', () async {
      final resolver = ManualResolver(
        callback: (ctx) async {
          // User creates a custom merge.
          final merged = <String, dynamic>{
            ...ctx.serverData,
            ...ctx.localOperation.payload,
            'merged': true,
          };
          return ConflictResult.resolved(
            data: merged,
            strategy: ConflictStrategy.manual,
          );
        },
      );

      final ctx = ConflictContext(
        localOperation: _makeOp(payload: {'title': 'Local', 'localOnly': 1}),
        serverData: {'title': 'Server', 'serverOnly': 2},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await resolver.resolve(ctx);
      expect(result.resolvedData!['title'], equals('Local'));
      expect(result.resolvedData!['localOnly'], equals(1));
      expect(result.resolvedData!['serverOnly'], equals(2));
      expect(result.resolvedData!['merged'], isTrue);
    });

    test('custom timeout is respected', () async {
      final resolver = ManualResolver(
        callback: (ctx) async {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return const ConflictResult.resolved(
            data: {'title': 'Eventually resolved'},
            strategy: ConflictStrategy.manual,
          );
        },
        timeout: const Duration(milliseconds: 50),
      );

      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server'},
        serverHlc: const HybridLogicalClock(
          wallTime: 5000,
          logicalCounter: 0,
          nodeId: 'server',
        ),
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await resolver.resolve(ctx);
      // Should have timed out and fallen back to LWW.
      expect(result.description, contains('timed out'));
    });

    test('callback that completes within timeout succeeds', () async {
      final resolver = ManualResolver(
        callback: (ctx) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return const ConflictResult.resolved(
            data: {'title': 'Quick resolve'},
            strategy: ConflictStrategy.manual,
          );
        },
        timeout: const Duration(seconds: 5),
      );

      final ctx = ConflictContext(
        localOperation: _makeOp(),
        serverData: {'title': 'Server'},
        modelType: 'Todo',
        recordId: 'r1',
      );

      final result = await resolver.resolve(ctx);
      expect(result.outcome, equals(ConflictOutcome.resolved));
      expect(result.resolvedData, equals({'title': 'Quick resolve'}));
    });
  });
}
