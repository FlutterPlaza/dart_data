import 'package:dart_data/src/conflict/conflict_log.dart';
import 'package:dart_data/src/conflict/conflict_resolver.dart';
import 'package:dart_data/src/model/annotations.dart';
import 'package:test/test.dart';

ConflictRecord _makeRecord({
  String id = '1',
  String modelType = 'Todo',
  String recordId = 'r1',
  ConflictStrategy strategy = ConflictStrategy.lastWriteWins,
  ConflictOutcome outcome = ConflictOutcome.resolved,
  Map<String, dynamic>? resolvedData,
}) {
  return ConflictRecord(
    id: id,
    modelType: modelType,
    recordId: recordId,
    strategy: strategy,
    outcome: outcome,
    localData: {'title': 'Local'},
    serverData: {'title': 'Server'},
    resolvedData: resolvedData ?? {'title': 'Resolved'},
    timestamp: DateTime.utc(2025, 7, 1),
  );
}

void main() {
  group('ConflictLog', () {
    test('starts empty', () {
      final log = ConflictLog();
      expect(log.isEmpty, isTrue);
      expect(log.length, equals(0));
      expect(log.records, isEmpty);
    });

    test('adds and retrieves records', () {
      final log = ConflictLog();
      final record = _makeRecord();
      log.add(record);
      expect(log.length, equals(1));
      expect(log.records.first.id, equals('1'));
    });

    test('respects maxSize and evicts oldest', () {
      final log = ConflictLog(maxSize: 3);
      log.add(_makeRecord(id: '1'));
      log.add(_makeRecord(id: '2'));
      log.add(_makeRecord(id: '3'));
      log.add(_makeRecord(id: '4'));

      expect(log.length, equals(3));
      // Oldest (id=1) should have been evicted.
      expect(log.records.map((r) => r.id), equals(['2', '3', '4']));
    });

    test('filters by model type', () {
      final log = ConflictLog();
      log.add(_makeRecord(id: '1', modelType: 'Todo'));
      log.add(_makeRecord(id: '2', modelType: 'User'));
      log.add(_makeRecord(id: '3', modelType: 'Todo'));

      final todoRecords = log.forModelType('Todo');
      expect(todoRecords, hasLength(2));
      expect(todoRecords.map((r) => r.id), equals(['1', '3']));
    });

    test('filters by record ID', () {
      final log = ConflictLog();
      log.add(_makeRecord(id: '1', recordId: 'r1'));
      log.add(_makeRecord(id: '2', recordId: 'r2'));
      log.add(_makeRecord(id: '3', recordId: 'r1'));

      final r1Records = log.forRecord('r1');
      expect(r1Records, hasLength(2));
    });

    test('filters by outcome', () {
      final log = ConflictLog();
      log.add(_makeRecord(id: '1', outcome: ConflictOutcome.resolved));
      log.add(_makeRecord(id: '2', outcome: ConflictOutcome.unresolved));
      log.add(_makeRecord(id: '3', outcome: ConflictOutcome.resolved));

      expect(log.withOutcome(ConflictOutcome.resolved), hasLength(2));
      expect(log.withOutcome(ConflictOutcome.unresolved), hasLength(1));
    });

    test('clears all records', () {
      final log = ConflictLog();
      log.add(_makeRecord(id: '1'));
      log.add(_makeRecord(id: '2'));
      log.clear();
      expect(log.isEmpty, isTrue);
    });

    test('toString on ConflictRecord', () {
      final record = _makeRecord();
      expect(record.toString(), contains('ConflictRecord'));
      expect(record.toString(), contains('Todo'));
    });
  });
}
