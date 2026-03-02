import 'package:dart_data/src/migration/migration.dart';
import 'package:dart_data/src/migration/migration_engine.dart';
import 'package:dart_data/src/migration/schema_introspector.dart';
import 'package:dart_data/src/model/field_types.dart';
import 'package:dart_data/src/model/sync_model_base.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

class _TestSchema extends ModelSchema<Map<String, dynamic>> {
  @override
  final String modelName;
  @override
  final String tableName;
  @override
  final List<ColumnDefinition> columns;
  @override
  final List<IndexDefinition> indexes;

  _TestSchema({
    required this.modelName,
    required this.tableName,
    required this.columns,
    this.indexes = const [],
  });

  @override
  Map<String, dynamic> fromJson(Map<String, dynamic> json) => json;
  @override
  Map<String, dynamic> toJson(Map<String, dynamic> model) => model;
  @override
  String getId(Map<String, dynamic> model) => model['id'] as String;
}

_TestSchema _todoSchemaV1() => _TestSchema(
  modelName: 'Todo',
  tableName: 'todos',
  columns: [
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
      name: 'completed',
      dartName: 'completed',
      sqliteType: SqliteType.integer,
    ),
  ],
  indexes: [
    const IndexDefinition(name: 'idx_todos_title', columns: ['title']),
  ],
);

_TestSchema _todoSchemaV2() => _TestSchema(
  modelName: 'Todo',
  tableName: 'todos',
  columns: [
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
      name: 'completed',
      dartName: 'completed',
      sqliteType: SqliteType.integer,
    ),
    const ColumnDefinition(
      name: 'priority',
      dartName: 'priority',
      sqliteType: SqliteType.integer,
      nullable: true,
    ),
  ],
  indexes: [
    const IndexDefinition(name: 'idx_todos_title', columns: ['title']),
    const IndexDefinition(name: 'idx_todos_priority', columns: ['priority']),
  ],
);

_TestSchema _userSchema() => _TestSchema(
  modelName: 'User',
  tableName: 'users',
  columns: [
    const ColumnDefinition(
      name: 'id',
      dartName: 'id',
      sqliteType: SqliteType.text,
      isPrimaryKey: true,
    ),
    const ColumnDefinition(
      name: 'name',
      dartName: 'name',
      sqliteType: SqliteType.text,
    ),
    const ColumnDefinition(
      name: 'email',
      dartName: 'email',
      sqliteType: SqliteType.text,
    ),
  ],
  indexes: [
    const IndexDefinition(
      name: 'idx_users_email',
      columns: ['email'],
      unique: true,
    ),
  ],
);

void main() {
  late Database db;
  late MigrationEngine engine;
  late SchemaIntrospector introspector;

  setUp(() {
    db = sqlite3.open(':memory:');
    engine = MigrationEngine(db);
    introspector = SchemaIntrospector(db);
  });

  tearDown(() {
    db.dispose();
  });

  group('MigrationEngine', () {
    group('fresh database', () {
      test('creates all tables on first run', () async {
        final result = await engine.migrate([
          _todoSchemaV1(),
          _userSchema(),
        ], const MigrationConfig(schemaVersion: 1));

        expect(result.isFirstRun, isTrue);
        expect(result.fromVersion, 0);
        expect(result.toVersion, 1);
        expect(introspector.tableExists('todos'), isTrue);
        expect(introspector.tableExists('users'), isTrue);
      });

      test('sets user version', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));
        expect(introspector.getUserVersion(), 1);
      });

      test('creates indexes', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));
        final indexes = introspector.getTableIndexes('todos');
        expect(indexes.any((i) => i.name == 'idx_todos_title'), isTrue);
      });

      test('creates metadata columns', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));
        final columns = introspector.getTableColumns('todos');
        final names = columns.map((c) => c.name).toSet();
        expect(
          names,
          containsAll([
            '_created_at',
            '_updated_at',
            '_deleted_at',
            '_last_synced_at',
          ]),
        );
      });

      test('records migration history', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));
        final history = engine.getMigrationHistory();
        expect(history.length, 1);
        expect(history[0].version, 1);
        expect(history[0].description, 'Initial schema creation');
      });
    });

    group('auto-migration', () {
      test('adds new column', () async {
        // First run.
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        // Simulate schema change: add priority column.
        final result = await engine.migrate([
          _todoSchemaV2(),
        ], const MigrationConfig(schemaVersion: 2));

        expect(result.fromVersion, 1);
        expect(result.toVersion, 2);
        expect(result.autoMigrationsApplied, 1);

        final columns = introspector.getTableColumns('todos');
        expect(columns.any((c) => c.name == 'priority'), isTrue);
      });

      test('adds new index', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        await engine.migrate([
          _todoSchemaV2(),
        ], const MigrationConfig(schemaVersion: 2));

        final indexes = introspector.getTableIndexes('todos');
        expect(indexes.any((i) => i.name == 'idx_todos_priority'), isTrue);
      });

      test('adds new table', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        await engine.migrate([
          _todoSchemaV1(),
          _userSchema(),
        ], const MigrationConfig(schemaVersion: 2));

        expect(introspector.tableExists('users'), isTrue);
      });

      test('handles column removal via rebuild', () async {
        await engine.migrate([
          _todoSchemaV2(),
        ], const MigrationConfig(schemaVersion: 1));

        // Insert data.
        db.execute(
          "INSERT INTO todos (id, title, completed, priority) VALUES ('1', 'Test', 0, 5)",
        );

        // Remove priority.
        final result = await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 2));

        expect(result.autoMigrationsApplied, 1);
        expect(result.appliedDiffs.first.requiresRebuild, isTrue);

        final columns = introspector.getTableColumns('todos');
        expect(columns.any((c) => c.name == 'priority'), isFalse);

        // Data preserved.
        final rows = db.select('SELECT * FROM todos');
        expect(rows.length, 1);
        expect(rows[0]['title'], 'Test');
      });

      test('skips when no changes needed', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        final result = await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 2));

        expect(result.autoMigrationsApplied, 0);
      });

      test('can be disabled', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        await engine.migrate([
          _todoSchemaV2(),
        ], const MigrationConfig(schemaVersion: 2, autoMigrate: false));

        // Priority column should NOT have been added.
        final columns = introspector.getTableColumns('todos');
        expect(columns.any((c) => c.name == 'priority'), isFalse);
      });
    });

    group('custom migration steps', () {
      test('runs pending steps in order', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        final executionOrder = <int>[];
        final result = await engine.migrate(
          [_todoSchemaV1()],
          MigrationConfig(
            schemaVersion: 3,
            migrations: [
              MigrationStep(
                version: 3,
                description: 'Step 3',
                up: (db) async => executionOrder.add(3),
              ),
              MigrationStep(
                version: 2,
                description: 'Step 2',
                up: (db) async => executionOrder.add(2),
              ),
            ],
          ),
        );

        expect(executionOrder, [2, 3]);
        expect(result.customMigrationsApplied, 2);
      });

      test('skips already-applied steps', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 2));

        var stepRan = false;
        await engine.migrate(
          [_todoSchemaV1()],
          MigrationConfig(
            schemaVersion: 3,
            migrations: [
              MigrationStep(
                version: 1,
                description: 'Old step',
                up: (db) async => stepRan = true,
              ),
              MigrationStep(
                version: 3,
                description: 'New step',
                up: (db) async {},
              ),
            ],
          ),
        );

        expect(stepRan, isFalse);
      });

      test('throws MigrationException on step failure', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        expect(
          () => engine.migrate(
            [_todoSchemaV1()],
            MigrationConfig(
              schemaVersion: 2,
              migrations: [
                MigrationStep(
                  version: 2,
                  description: 'Bad step',
                  up: (db) async => throw Exception('Boom'),
                ),
              ],
            ),
          ),
          throwsA(isA<MigrationException>()),
        );
      });

      test('records custom step in history', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        await engine.migrate(
          [_todoSchemaV1()],
          MigrationConfig(
            schemaVersion: 2,
            migrations: [
              MigrationStep(
                version: 2,
                description: 'Add priority data',
                up: (db) async {},
              ),
            ],
          ),
        );

        final history = engine.getMigrationHistory();
        expect(
          history.any((r) => r.description == 'Add priority data'),
          isTrue,
        );
      });
    });

    group('callbacks', () {
      test('onBeforeMigrate can abort migration', () async {
        final result = await engine.migrate(
          [_todoSchemaV1()],
          MigrationConfig(
            schemaVersion: 1,
            onBeforeMigrate: (from, to) async => false,
          ),
        );

        // Version stays 0, tables not created.
        expect(result.fromVersion, 0);
        expect(result.toVersion, 0);
        expect(introspector.tableExists('todos'), isFalse);
      });

      test('onBeforeMigrate allows migration when returning true', () async {
        await engine.migrate(
          [_todoSchemaV1()],
          MigrationConfig(
            schemaVersion: 1,
            onBeforeMigrate: (from, to) async => true,
          ),
        );

        expect(introspector.tableExists('todos'), isTrue);
      });

      test('onAfterMigrate is called after successful migration', () async {
        int? afterFrom;
        int? afterTo;

        await engine.migrate(
          [_todoSchemaV1()],
          MigrationConfig(
            schemaVersion: 1,
            onAfterMigrate: (from, to) async {
              afterFrom = from;
              afterTo = to;
            },
          ),
        );

        expect(afterFrom, 0);
        expect(afterTo, 1);
      });

      test('onAfterMigrate not called when version unchanged', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        var called = false;
        await engine.migrate(
          [_todoSchemaV1()],
          MigrationConfig(
            schemaVersion: 1,
            onAfterMigrate: (from, to) async => called = true,
          ),
        );

        expect(called, isFalse);
      });
    });

    group('version tracking', () {
      test('auto-detects version from migration steps', () async {
        final result = await engine.migrate(
          [_todoSchemaV1()],
          MigrationConfig(
            migrations: [
              MigrationStep(version: 5, description: 'V5', up: (db) async {}),
              MigrationStep(version: 3, description: 'V3', up: (db) async {}),
            ],
          ),
        );

        expect(result.toVersion, 5);
        expect(introspector.getUserVersion(), 5);
      });

      test('increments version when no schemaVersion or migrations', () async {
        // First run goes to v1.
        await engine.migrate([_todoSchemaV1()], const MigrationConfig());
        expect(introspector.getUserVersion(), 1);

        // Second run goes to v2.
        await engine.migrate([_todoSchemaV2()], const MigrationConfig());
        expect(introspector.getUserVersion(), 2);
      });
    });

    group('migration history', () {
      test('returns empty list for new database', () {
        final history = engine.getMigrationHistory();
        expect(history, isEmpty);
      });

      test('accumulates records', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));
        await engine.migrate([
          _todoSchemaV2(),
        ], const MigrationConfig(schemaVersion: 2));

        final history = engine.getMigrationHistory();
        expect(history.length, greaterThanOrEqualTo(2));
      });
    });

    group('NOT NULL column addition', () {
      test('adds NOT NULL column with zero default', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        // Insert data before adding non-null column.
        db.execute(
          "INSERT INTO todos (id, title, completed) VALUES ('1', 'Test', 0)",
        );

        // Add a NOT NULL column without explicit default.
        final v2 = _TestSchema(
          modelName: 'Todo',
          tableName: 'todos',
          columns: [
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
              name: 'completed',
              dartName: 'completed',
              sqliteType: SqliteType.integer,
            ),
            const ColumnDefinition(
              name: 'status',
              dartName: 'status',
              sqliteType: SqliteType.text,
            ),
          ],
        );

        await engine.migrate([v2], const MigrationConfig(schemaVersion: 2));

        final rows = db.select('SELECT status FROM todos');
        expect(rows[0]['status'], '');
      });
    });

    group('edge cases', () {
      test('handles multiple schemas with mixed changes', () async {
        await engine.migrate([
          _todoSchemaV1(),
          _userSchema(),
        ], const MigrationConfig(schemaVersion: 1));

        // Only change todo schema.
        final result = await engine.migrate([
          _todoSchemaV2(),
          _userSchema(),
        ], const MigrationConfig(schemaVersion: 2));

        expect(result.autoMigrationsApplied, 1); // Only todos changed.
      });

      test('migrations table itself survives migration', () async {
        await engine.migrate([
          _todoSchemaV1(),
        ], const MigrationConfig(schemaVersion: 1));

        expect(introspector.tableExists('_fd_migrations'), isTrue);
        final history = engine.getMigrationHistory();
        expect(history, isNotEmpty);
      });

      test('MigrationException has correct properties', () {
        const err = MigrationException(
          'Test error',
          failedVersion: 3,
          cause: 'root cause',
        );
        expect(err.message, 'Test error');
        expect(err.failedVersion, 3);
        expect(err.cause, 'root cause');
        expect(err.toString(), contains('Test error'));
        expect(err.toString(), contains('v3'));
      });
    });
  });
}
