import 'dart:async';

import 'package:dart_data/src/model/field_types.dart';
import 'package:dart_data/src/model/sync_model_base.dart';
import 'package:dart_data/src/storage/sqlite_storage.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Test schema
// ---------------------------------------------------------------------------

class TestSchema extends ModelSchema<Map<String, dynamic>> {
  @override
  String get modelName => 'TestModel';

  @override
  String get tableName => 'test_models';

  @override
  List<ColumnDefinition> get columns => [
    const ColumnDefinition(
      name: 'id',
      dartName: 'id',
      sqliteType: SqliteType.text,
      isPrimaryKey: true,
    ),
    const ColumnDefinition(
      name: 'title',
      dartName: 'title',
      sqliteType: SqliteType.text,
    ),
    const ColumnDefinition(
      name: 'count',
      dartName: 'count',
      sqliteType: SqliteType.integer,
      nullable: true,
    ),
    const ColumnDefinition(
      name: 'score',
      dartName: 'score',
      sqliteType: SqliteType.real,
      nullable: true,
    ),
    const ColumnDefinition(
      name: 'active',
      dartName: 'active',
      sqliteType: SqliteType.integer,
      defaultValue: 1,
    ),
  ];

  @override
  List<IndexDefinition> get indexes => [
    const IndexDefinition(name: 'idx_test_models_title', columns: ['title']),
  ];

  @override
  Map<String, dynamic> fromJson(Map<String, dynamic> json) => json;

  @override
  Map<String, dynamic> toJson(Map<String, dynamic> model) => model;

  @override
  String getId(Map<String, dynamic> model) => model['id'] as String;
}

/// A second schema for multi-table tests.
class OtherSchema extends ModelSchema<Map<String, dynamic>> {
  @override
  String get modelName => 'OtherModel';

  @override
  String get tableName => 'other_models';

  @override
  List<ColumnDefinition> get columns => [
    const ColumnDefinition(
      name: 'id',
      dartName: 'id',
      sqliteType: SqliteType.text,
      isPrimaryKey: true,
    ),
    const ColumnDefinition(
      name: 'value',
      dartName: 'value',
      sqliteType: SqliteType.text,
      nullable: true,
    ),
  ];

  @override
  List<IndexDefinition> get indexes => [];

  @override
  Map<String, dynamic> fromJson(Map<String, dynamic> json) => json;

  @override
  Map<String, dynamic> toJson(Map<String, dynamic> model) => model;

  @override
  String getId(Map<String, dynamic> model) => model['id'] as String;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late SqliteStorage storage;

  setUp(() async {
    storage = SqliteStorage(path: ':memory:');
    await storage.initialize();
    await storage.registerSchema(TestSchema());
  });

  tearDown(() async {
    if (storage.isInitialized) {
      await storage.close();
    }
  });

  // -------------------------------------------------------------------------
  // Initialization
  // -------------------------------------------------------------------------

  group('Initialization', () {
    test('initializes successfully', () async {
      final s = SqliteStorage(path: ':memory:');
      await s.initialize();
      expect(s.isInitialized, isTrue);
      await s.close();
    });

    test('isInitialized returns true after init', () {
      expect(storage.isInitialized, isTrue);
    });

    test('throws if used before initialization', () async {
      final s = SqliteStorage(path: ':memory:');
      expect(s.isInitialized, isFalse);
      expect(() => s.findAll('test_models'), throwsA(isA<StateError>()));
    });

    test('can create in-memory database', () async {
      final s = SqliteStorage(path: ':memory:');
      await s.initialize();
      expect(s.isInitialized, isTrue);

      await s.registerSchema(TestSchema());
      final inserted = await s.insert('test_models', {
        'id': 'mem-1',
        'title': 'Memory',
      });
      expect(inserted['id'], 'mem-1');
      await s.close();
    });
  });

  // -------------------------------------------------------------------------
  // Schema Registration
  // -------------------------------------------------------------------------

  group('Schema Registration', () {
    test('creates table from schema', () async {
      // Table should already exist from setUp. Inserting should work.
      final result = await storage.insert('test_models', {
        'id': 'schema-1',
        'title': 'Hello',
      });
      expect(result['title'], 'Hello');
    });

    test('creates indexes from schema', () {
      // Query sqlite_master for the index.
      final rows = storage.db.select(
        "SELECT name FROM sqlite_master WHERE type='index' AND name=?",
        ['idx_test_models_title'],
      );
      expect(rows, isNotEmpty);
    });

    test('adds metadata columns', () async {
      final result = await storage.insert('test_models', {
        'id': 'meta-1',
        'title': 'Meta',
      });
      expect(result.containsKey('_created_at'), isTrue);
      expect(result.containsKey('_updated_at'), isTrue);
      // _deleted_at and _last_synced_at should exist in the DB (nullable).
      final row = await storage.findById('test_models', 'meta-1');
      expect(row, isNotNull);
      expect(row!.containsKey('_deleted_at'), isTrue);
      expect(row.containsKey('_last_synced_at'), isTrue);
      expect(row['_deleted_at'], isNull);
      expect(row['_last_synced_at'], isNull);
    });

    test('registers multiple schemas', () async {
      await storage.registerSchema(OtherSchema());

      await storage.insert('other_models', {'id': 'o-1', 'value': 'x'});
      final result = await storage.findById('other_models', 'o-1');
      expect(result, isNotNull);
      expect(result!['value'], 'x');
    });

    test('re-registering same schema is idempotent', () async {
      // Register again -- should not throw.
      await storage.registerSchema(TestSchema());

      // Data should still be accessible.
      await storage.insert('test_models', {'id': 'idem-1', 'title': 'Idem'});
      final result = await storage.findById('test_models', 'idem-1');
      expect(result, isNotNull);
    });
  });

  // -------------------------------------------------------------------------
  // Insert
  // -------------------------------------------------------------------------

  group('Insert', () {
    test('inserts a record', () async {
      final result = await storage.insert('test_models', {
        'id': 'ins-1',
        'title': 'Inserted',
      });
      expect(result['id'], 'ins-1');
      expect(result['title'], 'Inserted');
    });

    test('returns inserted data with metadata', () async {
      final result = await storage.insert('test_models', {
        'id': 'ins-2',
        'title': 'WithMeta',
      });
      expect(result['_created_at'], isA<int>());
      expect(result['_updated_at'], isA<int>());
    });

    test('sets _created_at automatically', () async {
      final before = DateTime.now().toUtc().millisecondsSinceEpoch;
      final result = await storage.insert('test_models', {
        'id': 'ins-3',
        'title': 'CreatedAt',
      });
      final after = DateTime.now().toUtc().millisecondsSinceEpoch;
      final createdAt = result['_created_at'] as int;

      expect(createdAt, greaterThanOrEqualTo(before));
      expect(createdAt, lessThanOrEqualTo(after));
    });

    test('sets _updated_at automatically', () async {
      final before = DateTime.now().toUtc().millisecondsSinceEpoch;
      final result = await storage.insert('test_models', {
        'id': 'ins-4',
        'title': 'UpdatedAt',
      });
      final after = DateTime.now().toUtc().millisecondsSinceEpoch;
      final updatedAt = result['_updated_at'] as int;

      expect(updatedAt, greaterThanOrEqualTo(before));
      expect(updatedAt, lessThanOrEqualTo(after));
    });

    test('handles null fields', () async {
      final result = await storage.insert('test_models', {
        'id': 'ins-5',
        'title': 'NullFields',
        'count': null,
        'score': null,
      });
      expect(result['count'], isNull);
      expect(result['score'], isNull);
    });

    test('handles all SQLite types', () async {
      final result = await storage.insert('test_models', {
        'id': 'ins-6',
        'title': 'AllTypes',
        'count': 42,
        'score': 3.14,
        'active': 1,
      });
      expect(result['id'], isA<String>());
      expect(result['title'], isA<String>());
      expect(result['count'], 42);
      expect(result['score'], closeTo(3.14, 0.001));
      expect(result['active'], 1);
    });
  });

  // -------------------------------------------------------------------------
  // Update
  // -------------------------------------------------------------------------

  group('Update', () {
    test('updates existing record', () async {
      await storage.insert('test_models', {
        'id': 'upd-1',
        'title': 'Original',
        'count': 1,
      });
      final updated = await storage.update('test_models', 'upd-1', {
        'title': 'Updated',
        'count': 2,
      });
      expect(updated['title'], 'Updated');
      expect(updated['count'], 2);
    });

    test('updates _updated_at timestamp', () async {
      final inserted = await storage.insert('test_models', {
        'id': 'upd-2',
        'title': 'Before',
      });
      final insertedAt = inserted['_updated_at'] as int;

      // Small delay to ensure timestamp difference.
      await Future<void>.delayed(const Duration(milliseconds: 2));

      final updated = await storage.update('test_models', 'upd-2', {
        'title': 'After',
      });
      final updatedAt = updated['_updated_at'] as int;

      expect(updatedAt, greaterThanOrEqualTo(insertedAt));
    });

    test('preserves _created_at on update', () async {
      final inserted = await storage.insert('test_models', {
        'id': 'upd-3',
        'title': 'Before',
      });
      final createdAt = inserted['_created_at'];

      final updated = await storage.update('test_models', 'upd-3', {
        'title': 'After',
      });
      expect(updated['_created_at'], createdAt);
    });

    test('partial update (only specified fields)', () async {
      await storage.insert('test_models', {
        'id': 'upd-4',
        'title': 'Original',
        'count': 10,
        'score': 1.5,
      });
      final updated = await storage.update('test_models', 'upd-4', {
        'count': 20,
      });
      expect(updated['title'], 'Original'); // unchanged
      expect(updated['count'], 20); // changed
      expect(updated['score'], 1.5); // unchanged
    });

    test('throws for non-existent record', () async {
      expect(
        () => storage.update('test_models', 'non-existent', {'title': 'X'}),
        throwsA(isA<StateError>()),
      );
    });
  });

  // -------------------------------------------------------------------------
  // Delete
  // -------------------------------------------------------------------------

  group('Delete', () {
    test('soft deletes by default (sets _deleted_at)', () async {
      await storage.insert('test_models', {'id': 'del-1', 'title': 'Soft'});
      await storage.delete('test_models', 'del-1');

      // Should not appear in regular findById.
      final result = await storage.findById('test_models', 'del-1');
      expect(result, isNull);

      // Should appear when including deleted.
      final deleted = await storage.findById(
        'test_models',
        'del-1',
        includeDeleted: true,
      );
      expect(deleted, isNotNull);
      expect(deleted!['_deleted_at'], isNotNull);
    });

    test('hard deletes when specified', () async {
      await storage.insert('test_models', {'id': 'del-2', 'title': 'Hard'});
      await storage.delete('test_models', 'del-2', hard: true);

      final result = await storage.findById(
        'test_models',
        'del-2',
        includeDeleted: true,
      );
      expect(result, isNull);
    });

    test('soft-deleted records excluded from findAll by default', () async {
      await storage.insert('test_models', {'id': 'del-3', 'title': 'A'});
      await storage.insert('test_models', {'id': 'del-4', 'title': 'B'});
      await storage.delete('test_models', 'del-3');

      final all = await storage.findAll('test_models');
      final ids = all.map((r) => r['id']).toList();
      expect(ids, contains('del-4'));
      expect(ids, isNot(contains('del-3')));
    });

    test('soft-deleted records included when includeDeleted: true', () async {
      await storage.insert('test_models', {'id': 'del-5', 'title': 'C'});
      await storage.insert('test_models', {'id': 'del-6', 'title': 'D'});
      await storage.delete('test_models', 'del-5');

      final all = await storage.findAll('test_models', includeDeleted: true);
      final ids = all.map((r) => r['id']).toList();
      expect(ids, contains('del-5'));
      expect(ids, contains('del-6'));
    });
  });

  // -------------------------------------------------------------------------
  // FindById
  // -------------------------------------------------------------------------

  group('FindById', () {
    test('finds existing record', () async {
      await storage.insert('test_models', {'id': 'fb-1', 'title': 'Found'});
      final result = await storage.findById('test_models', 'fb-1');
      expect(result, isNotNull);
      expect(result!['title'], 'Found');
    });

    test('returns null for non-existent ID', () async {
      final result = await storage.findById('test_models', 'no-such-id');
      expect(result, isNull);
    });

    test('excludes soft-deleted by default', () async {
      await storage.insert('test_models', {'id': 'fb-2', 'title': 'Deleted'});
      await storage.delete('test_models', 'fb-2');

      final result = await storage.findById('test_models', 'fb-2');
      expect(result, isNull);
    });

    test('includes soft-deleted when requested', () async {
      await storage.insert('test_models', {'id': 'fb-3', 'title': 'Deleted'});
      await storage.delete('test_models', 'fb-3');

      final result = await storage.findById(
        'test_models',
        'fb-3',
        includeDeleted: true,
      );
      expect(result, isNotNull);
      expect(result!['_deleted_at'], isNotNull);
    });
  });

  // -------------------------------------------------------------------------
  // FindAll
  // -------------------------------------------------------------------------

  group('FindAll', () {
    setUp(() async {
      // Insert test data with explicit ordering values.
      await storage.insert('test_models', {
        'id': 'fa-1',
        'title': 'Alpha',
        'count': 3,
      });
      await storage.insert('test_models', {
        'id': 'fa-2',
        'title': 'Beta',
        'count': 1,
      });
      await storage.insert('test_models', {
        'id': 'fa-3',
        'title': 'Gamma',
        'count': 2,
      });
    });

    test('returns all records', () async {
      final all = await storage.findAll('test_models');
      expect(all.length, 3);
    });

    test('filters with WHERE clause', () async {
      final filtered = await storage.findAll(
        'test_models',
        where: 'title = ?',
        whereArgs: ['Beta'],
      );
      expect(filtered.length, 1);
      expect(filtered.first['id'], 'fa-2');
    });

    test('orders by column ASC', () async {
      final ordered = await storage.findAll(
        'test_models',
        orderBy: 'count ASC',
      );
      expect(ordered[0]['id'], 'fa-2'); // count=1
      expect(ordered[1]['id'], 'fa-3'); // count=2
      expect(ordered[2]['id'], 'fa-1'); // count=3
    });

    test('orders by column DESC', () async {
      final ordered = await storage.findAll(
        'test_models',
        orderBy: 'count DESC',
      );
      expect(ordered[0]['id'], 'fa-1'); // count=3
      expect(ordered[1]['id'], 'fa-3'); // count=2
      expect(ordered[2]['id'], 'fa-2'); // count=1
    });

    test('limits results', () async {
      final limited = await storage.findAll(
        'test_models',
        orderBy: 'count ASC',
        limit: 2,
      );
      expect(limited.length, 2);
    });

    test('offsets results', () async {
      final offset = await storage.findAll(
        'test_models',
        orderBy: 'count ASC',
        limit: 2,
        offset: 1,
      );
      expect(offset.length, 2);
      expect(offset[0]['id'], 'fa-3'); // count=2
      expect(offset[1]['id'], 'fa-1'); // count=3
    });

    test('combines where + orderBy + limit + offset', () async {
      // count > 0 matches all three; order by count ASC, skip 1, take 1
      final result = await storage.findAll(
        'test_models',
        where: 'count > ?',
        whereArgs: [0],
        orderBy: 'count ASC',
        limit: 1,
        offset: 1,
      );
      expect(result.length, 1);
      expect(result.first['id'], 'fa-3'); // count=2
    });
  });

  // -------------------------------------------------------------------------
  // Count
  // -------------------------------------------------------------------------

  group('Count', () {
    setUp(() async {
      await storage.insert('test_models', {
        'id': 'cnt-1',
        'title': 'X',
        'count': 5,
      });
      await storage.insert('test_models', {
        'id': 'cnt-2',
        'title': 'Y',
        'count': 10,
      });
      await storage.insert('test_models', {
        'id': 'cnt-3',
        'title': 'Z',
        'count': 15,
      });
    });

    test('counts all records', () async {
      final c = await storage.count('test_models');
      expect(c, 3);
    });

    test('counts with WHERE filter', () async {
      final c = await storage.count(
        'test_models',
        where: 'count > ?',
        whereArgs: [7],
      );
      expect(c, 2);
    });
  });

  // -------------------------------------------------------------------------
  // Transaction
  // -------------------------------------------------------------------------

  group('Transaction', () {
    test('commits all operations', () async {
      await storage.transaction(() async {
        await storage.insert('test_models', {'id': 'tx-1', 'title': 'A'});
        await storage.insert('test_models', {'id': 'tx-2', 'title': 'B'});
      });

      final a = await storage.findById('test_models', 'tx-1');
      final b = await storage.findById('test_models', 'tx-2');
      expect(a, isNotNull);
      expect(b, isNotNull);
    });

    test('rolls back on error', () async {
      try {
        await storage.transaction(() async {
          await storage.insert('test_models', {'id': 'tx-3', 'title': 'C'});
          throw Exception('Intentional failure');
        });
      } catch (_) {
        // Expected.
      }

      final result = await storage.findById('test_models', 'tx-3');
      expect(result, isNull);
    });

    test('nested operations work', () async {
      await storage.transaction(() async {
        await storage.insert('test_models', {'id': 'tx-4', 'title': 'D'});
        // Nested transaction call -- runs inline since we are already in a tx.
        await storage.transaction(() async {
          await storage.insert('test_models', {'id': 'tx-5', 'title': 'E'});
        });
      });

      final d = await storage.findById('test_models', 'tx-4');
      final e = await storage.findById('test_models', 'tx-5');
      expect(d, isNotNull);
      expect(e, isNotNull);
    });
  });

  // -------------------------------------------------------------------------
  // Watch
  // -------------------------------------------------------------------------

  group('Watch', () {
    test('emits current value immediately', () async {
      await storage.insert('test_models', {'id': 'w-1', 'title': 'Watch'});

      final stream = storage.watch('test_models', 'w-1');
      final first = await stream.first;
      expect(first, isNotNull);
      expect(first!['title'], 'Watch');
    });

    test('emits on update', () async {
      await storage.insert('test_models', {'id': 'w-2', 'title': 'Before'});

      final stream = storage.watch('test_models', 'w-2');
      final results = <Map<String, dynamic>?>[];

      final sub = stream.listen((event) {
        results.add(event);
      });

      // Wait for the initial emission.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await storage.update('test_models', 'w-2', {'title': 'After'});

      // Wait for the update emission.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(results.length, greaterThanOrEqualTo(2));
      expect(results.first!['title'], 'Before');
      expect(results.last!['title'], 'After');

      await sub.cancel();
    });

    test('emits null on delete', () async {
      await storage.insert('test_models', {'id': 'w-3', 'title': 'ToDelete'});

      final stream = storage.watch('test_models', 'w-3');
      final results = <Map<String, dynamic>?>[];

      final sub = stream.listen((event) {
        results.add(event);
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Soft delete -- watch excludes deleted by default, so should emit null.
      await storage.delete('test_models', 'w-3');

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(results.length, greaterThanOrEqualTo(2));
      expect(results.first, isNotNull);
      expect(results.last, isNull);

      await sub.cancel();
    });

    test('can cancel stream', () async {
      await storage.insert('test_models', {'id': 'w-4', 'title': 'Cancel'});

      final stream = storage.watch('test_models', 'w-4');
      final sub = stream.listen((_) {});

      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Should not throw.
      await sub.cancel();

      // Updating after cancel should not cause issues.
      await storage.update('test_models', 'w-4', {'title': 'AfterCancel'});
    });
  });

  // -------------------------------------------------------------------------
  // WatchAll
  // -------------------------------------------------------------------------

  group('WatchAll', () {
    test('emits current values immediately', () async {
      await storage.insert('test_models', {'id': 'wa-1', 'title': 'A'});
      await storage.insert('test_models', {'id': 'wa-2', 'title': 'B'});

      final stream = storage.watchAll('test_models');
      final first = await stream.first;
      expect(first.length, 2);
    });

    test('emits on insert', () async {
      await storage.insert('test_models', {'id': 'wa-3', 'title': 'Initial'});

      final stream = storage.watchAll('test_models');
      final results = <List<Map<String, dynamic>>>[];

      final sub = stream.listen((event) {
        results.add(event);
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      await storage.insert('test_models', {'id': 'wa-4', 'title': 'New'});

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(results.length, greaterThanOrEqualTo(2));
      expect(results.first.length, 1);
      expect(results.last.length, 2);

      await sub.cancel();
    });

    test('emits on update', () async {
      await storage.insert('test_models', {'id': 'wa-5', 'title': 'Old'});

      final stream = storage.watchAll('test_models');
      final results = <List<Map<String, dynamic>>>[];

      final sub = stream.listen((event) {
        results.add(event);
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      await storage.update('test_models', 'wa-5', {'title': 'New'});

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(results.length, greaterThanOrEqualTo(2));
      expect(results.last.first['title'], 'New');

      await sub.cancel();
    });

    test('emits on delete', () async {
      await storage.insert('test_models', {'id': 'wa-6', 'title': 'A'});
      await storage.insert('test_models', {'id': 'wa-7', 'title': 'B'});

      final stream = storage.watchAll('test_models');
      final results = <List<Map<String, dynamic>>>[];

      final sub = stream.listen((event) {
        results.add(event);
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      await storage.delete('test_models', 'wa-6');

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(results.length, greaterThanOrEqualTo(2));
      expect(results.first.length, 2);
      expect(results.last.length, 1);

      await sub.cancel();
    });

    test('respects filter criteria', () async {
      await storage.insert('test_models', {
        'id': 'wa-8',
        'title': 'Match',
        'count': 10,
      });
      await storage.insert('test_models', {
        'id': 'wa-9',
        'title': 'NoMatch',
        'count': 5,
      });

      final stream = storage.watchAll(
        'test_models',
        where: 'count > ?',
        whereArgs: [7],
      );
      final first = await stream.first;
      expect(first.length, 1);
      expect(first.first['id'], 'wa-8');
    });
  });

  // -------------------------------------------------------------------------
  // ClearTable
  // -------------------------------------------------------------------------

  group('ClearTable', () {
    test('removes all records from table', () async {
      await storage.insert('test_models', {'id': 'ct-1', 'title': 'A'});
      await storage.insert('test_models', {'id': 'ct-2', 'title': 'B'});

      await storage.clearTable('test_models');

      final all = await storage.findAll('test_models', includeDeleted: true);
      expect(all, isEmpty);
    });

    test('does not affect other tables', () async {
      await storage.registerSchema(OtherSchema());

      await storage.insert('test_models', {'id': 'ct-3', 'title': 'A'});
      await storage.insert('other_models', {'id': 'o-1', 'value': 'X'});

      await storage.clearTable('test_models');

      final testRecords = await storage.findAll('test_models');
      final otherRecords = await storage.findAll('other_models');
      expect(testRecords, isEmpty);
      expect(otherRecords.length, 1);
    });
  });

  // -------------------------------------------------------------------------
  // Close
  // -------------------------------------------------------------------------

  group('Close', () {
    test('closes database', () async {
      final s = SqliteStorage(path: ':memory:');
      await s.initialize();
      expect(s.isInitialized, isTrue);

      await s.close();
      expect(s.isInitialized, isFalse);
    });

    test('throws if used after close', () async {
      final s = SqliteStorage(path: ':memory:');
      await s.initialize();
      await s.registerSchema(TestSchema());
      await s.close();

      expect(() => s.findAll('test_models'), throwsA(isA<StateError>()));
    });
  });
}
