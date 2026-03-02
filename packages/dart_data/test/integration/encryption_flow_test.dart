import 'package:dart_data/src/storage/encryption_config.dart';
import 'package:dart_data/src/storage/encryption_pragma.dart';
import 'package:dart_data/src/storage/sqlite_storage.dart';
import 'package:dart_data/src/migration/migration.dart';
import 'package:dart_data/src/migration/migration_engine.dart';
import 'package:dart_data/src/dart_data.dart';
import 'package:dart_data/src/model/field_types.dart';
import 'package:dart_data/src/model/sync_model_base.dart';
import 'package:test/test.dart';

class _TestSchema extends ModelSchema<Map<String, dynamic>> {
  @override
  final String modelName = 'Todo';
  @override
  final String tableName = 'todos';
  @override
  final List<ColumnDefinition> columns = const [
    ColumnDefinition(
      name: 'id',
      dartName: 'id',
      sqliteType: SqliteType.text,
      isPrimaryKey: true,
    ),
    ColumnDefinition(
      name: 'title',
      dartName: 'title',
      sqliteType: SqliteType.text,
    ),
    ColumnDefinition(
      name: 'completed',
      dartName: 'completed',
      sqliteType: SqliteType.integer,
    ),
  ];
  @override
  final List<IndexDefinition> indexes = const [
    IndexDefinition(name: 'idx_todos_title', columns: ['title']),
  ];

  @override
  Map<String, dynamic> fromJson(Map<String, dynamic> json) => json;
  @override
  Map<String, dynamic> toJson(Map<String, dynamic> model) => model;
  @override
  String getId(Map<String, dynamic> model) => model['id'] as String;
}

void main() {
  setUp(() {
    DartData.resetForTesting();
  });

  group('Encryption Integration Flow', () {
    test('SqliteStorage with spy encryption: full CRUD cycle', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'test-key-123'),
        pragmaRunner: spy,
      );

      await storage.initialize();
      await storage.registerSchema(_TestSchema());

      // Verify encryption was applied.
      expect(spy.applyEncryptionCalled, isTrue);
      expect(spy.lastAppliedConfig!.key, 'test-key-123');

      // Insert.
      await storage.insert('todos', {
        'id': '1',
        'title': 'Encrypted task',
        'completed': 0,
      });

      // Read.
      final result = await storage.findById('todos', '1');
      expect(result, isNotNull);
      expect(result!['title'], 'Encrypted task');

      // Update.
      await storage.update('todos', '1', {'completed': 1});
      final updated = await storage.findById('todos', '1');
      expect(updated!['completed'], 1);

      // Delete.
      await storage.delete('todos', '1');
      final deleted = await storage.findById('todos', '1');
      expect(deleted, isNull);

      await storage.close();
    });

    test('key rotation with spy', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'old-key'),
        pragmaRunner: spy,
      );

      await storage.initialize();
      await storage.registerSchema(_TestSchema());

      // Insert data.
      await storage.insert('todos', {
        'id': '1',
        'title': 'Before rotation',
        'completed': 0,
      });

      // Rotate key.
      await storage.rotateKey(EncryptionConfig(key: 'new-key'));
      expect(spy.rotateKeyCalled, isTrue);
      expect(spy.lastRotatedConfig!.key, 'new-key');

      // Data should still be accessible.
      final result = await storage.findById('todos', '1');
      expect(result!['title'], 'Before rotation');

      await storage.close();
    });

    test('encryption with migration engine', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(
          key: 'migration-key',
          kdfIterations: 100000,
        ),
        pragmaRunner: spy,
      );

      await storage.initialize();

      // Run migration.
      final engine = MigrationEngine(storage.db);
      final result = await engine.migrate([
        _TestSchema(),
      ], const MigrationConfig(schemaVersion: 1));

      expect(result.isFirstRun, isTrue);
      expect(result.toVersion, 1);

      // Register schema (safe no-op after migration).
      await storage.registerSchema(_TestSchema());

      // Insert and verify.
      await storage.insert('todos', {
        'id': '1',
        'title': 'Migrated + encrypted',
        'completed': 0,
      });

      final rows = await storage.findAll('todos');
      expect(rows.length, 1);
      expect(rows[0]['title'], 'Migrated + encrypted');

      // Verify encryption pragmas were applied.
      expect(spy.executedPragmas, contains("PRAGMA key = '***'"));
      expect(spy.executedPragmas, contains('PRAGMA kdf_iter = 100000'));

      await storage.close();
    });

    test('DartData.initialize with encryption and migration', () async {
      final spy = SpyEncryptionPragmaRunner();

      final fd = await DartData.initialize(
        schemas: [_TestSchema()],
        encryptionConfig: EncryptionConfig(key: 'fd-key'),
        pragmaRunner: spy,
        migrationConfig: const MigrationConfig(schemaVersion: 1),
      );

      // Verify migration ran.
      expect(fd.lastMigrationResult, isNotNull);
      expect(fd.lastMigrationResult!.isFirstRun, isTrue);
      expect(fd.lastMigrationResult!.toVersion, 1);

      // Verify encryption was applied.
      expect(spy.applyEncryptionCalled, isTrue);

      // CRUD works.
      final storage = fd.storage;
      await storage.insert('todos', {
        'id': '1',
        'title': 'DartData encrypted',
        'completed': 0,
      });
      final result = await storage.findById('todos', '1');
      expect(result!['title'], 'DartData encrypted');

      await fd.dispose();
    });

    test('DartData.initialize without encryption', () async {
      final fd = await DartData.initialize(
        schemas: [_TestSchema()],
        migrationConfig: const MigrationConfig(schemaVersion: 1),
      );

      expect(fd.lastMigrationResult, isNotNull);
      expect(fd.lastMigrationResult!.isFirstRun, isTrue);

      // CRUD works without encryption.
      await fd.storage.insert('todos', {
        'id': '1',
        'title': 'Unencrypted',
        'completed': 0,
      });
      final result = await fd.storage.findById('todos', '1');
      expect(result!['title'], 'Unencrypted');

      await fd.dispose();
    });

    test('DartData.initialize without migration', () async {
      final fd = await DartData.initialize(schemas: [_TestSchema()]);

      expect(fd.lastMigrationResult, isNull);

      // CRUD works.
      await fd.storage.insert('todos', {
        'id': '1',
        'title': 'No migration',
        'completed': 0,
      });
      final result = await fd.storage.findById('todos', '1');
      expect(result!['title'], 'No migration');

      await fd.dispose();
    });

    test('encryption config with all options', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(
          key: 'full-config-key',
          kdfIterations: 256000,
          pageSize: CipherPageSize.size8192,
        ),
        pragmaRunner: spy,
      );

      await storage.initialize();

      expect(spy.executedPragmas, contains("PRAGMA key = '***'"));
      expect(spy.executedPragmas, contains('PRAGMA kdf_iter = 256000'));
      expect(spy.executedPragmas, contains('PRAGMA cipher_page_size = 8192'));

      await storage.close();
    });

    test('encryption key failure prevents initialization', () async {
      final spy = SpyEncryptionPragmaRunner();
      spy.shouldFailValidation = true;

      expect(
        () => DartData.initialize(
          schemas: [_TestSchema()],
          encryptionConfig: EncryptionConfig(key: 'wrong-key'),
          pragmaRunner: spy,
        ),
        throwsA(isA<EncryptionKeyException>()),
      );
    });

    test('key rotation failure does not corrupt data', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'key'),
        pragmaRunner: spy,
      );

      await storage.initialize();
      await storage.registerSchema(_TestSchema());

      await storage.insert('todos', {
        'id': '1',
        'title': 'Important data',
        'completed': 0,
      });

      // Fail rotation.
      spy.shouldFailRotation = true;
      try {
        await storage.rotateKey(EncryptionConfig(key: 'new-key'));
      } catch (_) {}

      // Data should still be accessible.
      final result = await storage.findById('todos', '1');
      expect(result!['title'], 'Important data');

      await storage.close();
    });

    test('multiple sequential operations after encryption', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'bulk-key'),
        pragmaRunner: spy,
      );

      await storage.initialize();
      await storage.registerSchema(_TestSchema());

      // Bulk insert.
      for (var i = 0; i < 50; i++) {
        await storage.insert('todos', {
          'id': '$i',
          'title': 'Task $i',
          'completed': i % 2,
        });
      }

      // Verify all inserted.
      final count = await storage.count('todos');
      expect(count, 50);

      // Query.
      final completed = await storage.findAll(
        'todos',
        where: 'completed = ?',
        whereArgs: [1],
      );
      expect(completed.length, 25);

      await storage.close();
    });
  });
}
