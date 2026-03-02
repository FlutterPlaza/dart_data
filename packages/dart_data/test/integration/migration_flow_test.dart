import 'package:dart_data/src/migration/migration.dart';
import 'package:dart_data/src/migration/migration_engine.dart';
import 'package:dart_data/src/migration/schema_introspector.dart';
import 'package:dart_data/src/model/field_types.dart';
import 'package:dart_data/src/model/sync_model_base.dart';
import 'package:dart_data/src/storage/sqlite_storage.dart';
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

void main() {
  group('Migration Integration Flow', () {
    late Database db;
    late MigrationEngine engine;
    late SchemaIntrospector introspector;

    setUp(() {
      db = sqlite3.open(':memory:');
      db.execute('PRAGMA journal_mode=WAL');
      db.execute('PRAGMA foreign_keys=ON');
      engine = MigrationEngine(db);
      introspector = SchemaIntrospector(db);
    });

    tearDown(() {
      db.dispose();
    });

    test('full lifecycle: fresh → v1 → v2 → v3 with data', () async {
      // V1: Create initial schema.
      final todoV1 = _TestSchema(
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

      final r1 = await engine.migrate([
        todoV1,
      ], const MigrationConfig(schemaVersion: 1));
      expect(r1.isFirstRun, isTrue);
      expect(r1.toVersion, 1);

      // Insert data.
      db.execute(
        "INSERT INTO todos (id, title, completed, _created_at, _updated_at) "
        "VALUES ('1', 'Buy milk', 0, 1000, 1000)",
      );
      db.execute(
        "INSERT INTO todos (id, title, completed, _created_at, _updated_at) "
        "VALUES ('2', 'Write tests', 1, 2000, 2000)",
      );

      // V2: Add priority column + index.
      final todoV2 = _TestSchema(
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
          const IndexDefinition(
            name: 'idx_todos_priority',
            columns: ['priority'],
          ),
        ],
      );

      final r2 = await engine.migrate([
        todoV2,
      ], const MigrationConfig(schemaVersion: 2));
      expect(r2.isFirstRun, isFalse);
      expect(r2.fromVersion, 1);
      expect(r2.toVersion, 2);
      expect(r2.autoMigrationsApplied, 1);

      // Verify data preserved.
      final rows = db.select('SELECT * FROM todos ORDER BY id');
      expect(rows.length, 2);
      expect(rows[0]['title'], 'Buy milk');
      expect(rows[0]['priority'], isNull);

      // Verify new index exists.
      final indexes = introspector.getTableIndexes('todos');
      expect(indexes.any((i) => i.name == 'idx_todos_priority'), isTrue);

      // Set some priorities.
      db.execute("UPDATE todos SET priority = 1 WHERE id = '1'");
      db.execute("UPDATE todos SET priority = 3 WHERE id = '2'");

      // V3: Add 'status' column first (keep 'completed' for now), then run
      // a custom step to migrate data, then V4 removes 'completed'.
      // This is the realistic pattern: add new col → migrate data → remove old col.
      final todoV3 = _TestSchema(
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
            nullable: true,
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
          const IndexDefinition(
            name: 'idx_todos_priority',
            columns: ['priority'],
          ),
        ],
      );

      final r3 = await engine.migrate(
        [todoV3],
        MigrationConfig(
          schemaVersion: 3,
          migrations: [
            MigrationStep(
              version: 3,
              description: 'Migrate completed to status',
              up: (db) async {
                // Custom data migration: translate completed → status.
                db.execute(
                  "UPDATE todos SET status = CASE "
                  "WHEN completed = 1 THEN 'done' ELSE 'pending' END",
                );
              },
            ),
          ],
        ),
      );

      expect(r3.fromVersion, 2);
      expect(r3.toVersion, 3);
      expect(r3.autoMigrationsApplied, 1);
      expect(r3.customMigrationsApplied, 1);

      // Verify data migration.
      final v3Rows = db.select('SELECT * FROM todos ORDER BY id');
      expect(v3Rows.length, 2);
      expect(v3Rows[0]['title'], 'Buy milk');
      expect(v3Rows[0]['priority'], 1);
      expect(v3Rows[0]['status'], 'pending');
      expect(v3Rows[1]['status'], 'done');

      // 'status' column should exist.
      final columns = introspector.getTableColumns('todos');
      expect(columns.any((c) => c.name == 'status'), isTrue);

      // Verify version.
      expect(introspector.getUserVersion(), 3);
    });

    test('multi-table migration with data preservation', () async {
      final todoSchema = _TestSchema(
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
        ],
      );
      final userSchema = _TestSchema(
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
        ],
      );

      await engine.migrate([
        todoSchema,
        userSchema,
      ], const MigrationConfig(schemaVersion: 1));

      // Insert data in both tables.
      db.execute("INSERT INTO todos (id, title) VALUES ('t1', 'Task 1')");
      db.execute("INSERT INTO users (id, name) VALUES ('u1', 'Alice')");

      // V2: Add columns to both.
      final todoV2 = _TestSchema(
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
            name: 'done',
            dartName: 'done',
            sqliteType: SqliteType.integer,
            nullable: true,
          ),
        ],
      );
      final userV2 = _TestSchema(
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
            nullable: true,
          ),
        ],
      );

      final result = await engine.migrate([
        todoV2,
        userV2,
      ], const MigrationConfig(schemaVersion: 2));
      expect(result.autoMigrationsApplied, 2);

      // Data preserved.
      final todos = db.select('SELECT * FROM todos');
      expect(todos[0]['title'], 'Task 1');
      expect(todos[0]['done'], isNull);

      final users = db.select('SELECT * FROM users');
      expect(users[0]['name'], 'Alice');
      expect(users[0]['email'], isNull);
    });

    test('callbacks receive correct versions', () async {
      final beforeCalls = <List<int>>[];
      final afterCalls = <List<int>>[];

      final schema = _TestSchema(
        modelName: 'Todo',
        tableName: 'todos',
        columns: [
          const ColumnDefinition(
            name: 'id',
            dartName: 'id',
            sqliteType: SqliteType.text,
            isPrimaryKey: true,
          ),
        ],
      );

      await engine.migrate(
        [schema],
        MigrationConfig(
          schemaVersion: 1,
          onBeforeMigrate: (from, to) async {
            beforeCalls.add([from, to]);
            return true;
          },
          onAfterMigrate: (from, to) async {
            afterCalls.add([from, to]);
          },
        ),
      );

      expect(beforeCalls, [
        [0, 1],
      ]);
      expect(afterCalls, [
        [0, 1],
      ]);
    });

    test('custom migration step runs within transaction', () async {
      final schema = _TestSchema(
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
        ],
      );

      await engine.migrate([schema], const MigrationConfig(schemaVersion: 1));
      db.execute("INSERT INTO todos (id, title) VALUES ('1', 'Test')");

      // Failing step should rollback.
      try {
        await engine.migrate(
          [schema],
          MigrationConfig(
            schemaVersion: 2,
            migrations: [
              MigrationStep(
                version: 2,
                description: 'Failing step',
                up: (db) async {
                  db.execute(
                    "UPDATE todos SET title = 'Modified' WHERE id = '1'",
                  );
                  throw Exception('Rollback!');
                },
              ),
            ],
          ),
        );
      } catch (_) {}

      // Data should not be modified.
      final rows = db.select('SELECT title FROM todos');
      expect(rows[0]['title'], 'Test');
    });

    test('migration history tracks full lifecycle', () async {
      final schema = _TestSchema(
        modelName: 'Todo',
        tableName: 'todos',
        columns: [
          const ColumnDefinition(
            name: 'id',
            dartName: 'id',
            sqliteType: SqliteType.text,
            isPrimaryKey: true,
          ),
        ],
      );

      await engine.migrate([schema], const MigrationConfig(schemaVersion: 1));
      await engine.migrate([schema], const MigrationConfig(schemaVersion: 2));
      await engine.migrate([schema], const MigrationConfig(schemaVersion: 3));

      final history = engine.getMigrationHistory();
      expect(history.length, greaterThanOrEqualTo(3));
      expect(history.first.version, 1);
    });

    test('works with SqliteStorage flow', () async {
      final storage = SqliteStorage(path: ':memory:');
      await storage.initialize();

      final schema = _TestSchema(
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
        ],
      );

      // Run migration before registerSchema.
      final migrationEngine = MigrationEngine(storage.db);
      await migrationEngine.migrate([
        schema,
      ], const MigrationConfig(schemaVersion: 1));

      // registerSchema should be a safe no-op (table already exists).
      await storage.registerSchema(schema);

      // Insert and query.
      await storage.insert('todos', {'id': '1', 'title': 'Test'});
      final result = await storage.findById('todos', '1');
      expect(result, isNotNull);
      expect(result!['title'], 'Test');

      await storage.close();
    });

    test('index removal during migration', () async {
      final v1 = _TestSchema(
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
        ],
        indexes: [
          const IndexDefinition(name: 'idx_title', columns: ['title']),
          const IndexDefinition(
            name: 'idx_title_unique',
            columns: ['title'],
            unique: true,
          ),
        ],
      );

      await engine.migrate([v1], const MigrationConfig(schemaVersion: 1));
      expect(introspector.getTableIndexes('todos').length, 2);

      // V2: Remove the unique index.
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
        ],
        indexes: [
          const IndexDefinition(name: 'idx_title', columns: ['title']),
        ],
      );

      await engine.migrate([v2], const MigrationConfig(schemaVersion: 2));
      final indexes = introspector.getTableIndexes('todos');
      expect(indexes.length, 1);
      expect(indexes[0].name, 'idx_title');
    });

    test('NOT NULL column added to populated table', () async {
      final v1 = _TestSchema(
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
        ],
      );

      await engine.migrate([v1], const MigrationConfig(schemaVersion: 1));
      db.execute("INSERT INTO todos (id, title) VALUES ('1', 'Test')");

      // V2: Add NOT NULL integer column.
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
            name: 'priority',
            dartName: 'priority',
            sqliteType: SqliteType.integer,
          ),
        ],
      );

      await engine.migrate([v2], const MigrationConfig(schemaVersion: 2));

      // Existing row should have default 0.
      final rows = db.select('SELECT priority FROM todos');
      expect(rows[0]['priority'], 0);
    });

    test('type change with data preservation', () async {
      final v1 = _TestSchema(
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
            name: 'score',
            dartName: 'score',
            sqliteType: SqliteType.integer,
            nullable: true,
          ),
        ],
      );

      await engine.migrate([v1], const MigrationConfig(schemaVersion: 1));
      db.execute("INSERT INTO todos (id, score) VALUES ('1', 42)");

      // V2: Change score from INTEGER to REAL.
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
            name: 'score',
            dartName: 'score',
            sqliteType: SqliteType.real,
            nullable: true,
          ),
        ],
      );

      await engine.migrate([v2], const MigrationConfig(schemaVersion: 2));

      final rows = db.select('SELECT score FROM todos');
      expect(rows[0]['score'], 42.0);

      final cols = introspector.getTableColumns('todos');
      expect(cols.firstWhere((c) => c.name == 'score').type, 'REAL');
    });

    test('idempotent migration (same version)', () async {
      final schema = _TestSchema(
        modelName: 'Todo',
        tableName: 'todos',
        columns: [
          const ColumnDefinition(
            name: 'id',
            dartName: 'id',
            sqliteType: SqliteType.text,
            isPrimaryKey: true,
          ),
        ],
      );

      await engine.migrate([schema], const MigrationConfig(schemaVersion: 1));
      db.execute("INSERT INTO todos (id) VALUES ('1')");

      // Run again at same version.
      final result = await engine.migrate([
        schema,
      ], const MigrationConfig(schemaVersion: 1));

      expect(result.autoMigrationsApplied, 0);
      expect(result.customMigrationsApplied, 0);

      // Data untouched.
      final rows = db.select('SELECT * FROM todos');
      expect(rows.length, 1);
    });
  });
}
