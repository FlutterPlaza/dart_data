import 'package:dart_data/src/migration/migration.dart';
import 'package:dart_data/src/migration/schema_introspector.dart';
import 'package:dart_data/src/migration/table_rebuilder.dart';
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

void main() {
  late Database db;
  late TableRebuilder rebuilder;
  late SchemaIntrospector introspector;

  setUp(() {
    db = sqlite3.open(':memory:');
    db.execute('PRAGMA foreign_keys=ON');
    rebuilder = TableRebuilder(db);
    introspector = SchemaIntrospector(db);
  });

  tearDown(() {
    db.dispose();
  });

  /// Helper to create the initial table.
  void createInitialTable() {
    db.execute(
      'CREATE TABLE todos ('
      'id TEXT PRIMARY KEY, '
      'title TEXT NOT NULL, '
      'completed INTEGER NOT NULL, '
      'priority INTEGER, '
      '_created_at INTEGER, '
      '_updated_at INTEGER, '
      '_deleted_at INTEGER, '
      '_last_synced_at INTEGER'
      ')',
    );
    db.execute('CREATE INDEX idx_title ON todos (title)');
  }

  /// Helper to insert a test row.
  void insertRow(String id, String title, int completed, int priority) {
    db.execute(
      'INSERT INTO todos (id, title, completed, priority, _created_at) '
      'VALUES (?, ?, ?, ?, ?)',
      [id, title, completed, priority, 1000],
    );
  }

  group('TableRebuilder', () {
    test('rebuilds table preserving data', () {
      createInitialTable();
      insertRow('1', 'Task 1', 0, 1);
      insertRow('2', 'Task 2', 1, 2);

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
          const IndexDefinition(name: 'idx_title', columns: ['title']),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final rows = db.select('SELECT * FROM todos ORDER BY id');
      expect(rows.length, 2);
      expect(rows[0]['title'], 'Task 1');
      expect(rows[1]['title'], 'Task 2');
    });

    test('removes column during rebuild', () {
      createInitialTable();
      insertRow('1', 'Task 1', 0, 5);

      // New schema without 'priority' column.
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
          const ColumnDefinition(
            name: 'completed',
            dartName: 'completed',
            sqliteType: SqliteType.integer,
          ),
        ],
        indexes: [
          const IndexDefinition(name: 'idx_title', columns: ['title']),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [
            ColumnDiff(type: ColumnDiffType.removed, columnName: 'priority'),
          ],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final columns = introspector.getTableColumns('todos');
      expect(columns.any((c) => c.name == 'priority'), isFalse);

      final rows = db.select('SELECT * FROM todos');
      expect(rows.length, 1);
      expect(rows[0]['title'], 'Task 1');
    });

    test('changes column type during rebuild', () {
      createInitialTable();
      insertRow('1', 'Task 1', 0, 5);

      // Change 'priority' from INTEGER to REAL.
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
          const ColumnDefinition(
            name: 'completed',
            dartName: 'completed',
            sqliteType: SqliteType.integer,
          ),
          const ColumnDefinition(
            name: 'priority',
            dartName: 'priority',
            sqliteType: SqliteType.real,
            nullable: true,
          ),
        ],
        indexes: [
          const IndexDefinition(name: 'idx_title', columns: ['title']),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [
            ColumnDiff(
              type: ColumnDiffType.typeChanged,
              columnName: 'priority',
            ),
          ],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final columns = introspector.getTableColumns('todos');
      final priority = columns.firstWhere((c) => c.name == 'priority');
      expect(priority.type, 'REAL');

      // Data should be preserved (SQLite casts automatically).
      final rows = db.select('SELECT priority FROM todos');
      expect(rows[0]['priority'], 5.0);
    });

    test('changes nullability during rebuild', () {
      createInitialTable();
      insertRow('1', 'Task 1', 0, 5);

      // Make 'completed' nullable.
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
          const ColumnDefinition(
            name: 'completed',
            dartName: 'completed',
            sqliteType: SqliteType.integer,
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
          const IndexDefinition(name: 'idx_title', columns: ['title']),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [
            ColumnDiff(
              type: ColumnDiffType.nullabilityChanged,
              columnName: 'completed',
            ),
          ],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final columns = introspector.getTableColumns('todos');
      final completed = columns.firstWhere((c) => c.name == 'completed');
      expect(completed.notNull, isFalse);
    });

    test('recreates indexes after rebuild', () {
      createInitialTable();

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
          const IndexDefinition(name: 'idx_title', columns: ['title']),
          const IndexDefinition(name: 'idx_priority', columns: ['priority']),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final indexes = introspector.getTableIndexes('todos');
      expect(indexes.length, 2);
      expect(indexes.any((i) => i.name == 'idx_title'), isTrue);
      expect(indexes.any((i) => i.name == 'idx_priority'), isTrue);
    });

    test('preserves metadata columns', () {
      createInitialTable();
      insertRow('1', 'Task 1', 0, 5);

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
          const ColumnDefinition(
            name: 'completed',
            dartName: 'completed',
            sqliteType: SqliteType.integer,
          ),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [
            ColumnDiff(type: ColumnDiffType.removed, columnName: 'priority'),
          ],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final columns = introspector.getTableColumns('todos');
      expect(columns.any((c) => c.name == '_created_at'), isTrue);
      expect(columns.any((c) => c.name == '_updated_at'), isTrue);
      expect(columns.any((c) => c.name == '_deleted_at'), isTrue);
      expect(columns.any((c) => c.name == '_last_synced_at'), isTrue);

      // Check data preserved.
      final rows = db.select('SELECT _created_at FROM todos');
      expect(rows[0]['_created_at'], 1000);
    });

    test('handles empty table during rebuild', () {
      createInitialTable();
      // No data inserted.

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

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [
            ColumnDiff(type: ColumnDiffType.removed, columnName: 'completed'),
            ColumnDiff(type: ColumnDiffType.removed, columnName: 'priority'),
          ],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      expect(introspector.tableExists('todos'), isTrue);
      final columns = introspector.getTableColumns('todos');
      final names = columns.map((c) => c.name).toSet();
      expect(names, contains('id'));
      expect(names, contains('title'));
      expect(names.contains('completed'), isFalse);
      expect(names.contains('priority'), isFalse);
    });

    test('cleans up temp table on success', () {
      createInitialTable();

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

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [
            ColumnDiff(type: ColumnDiffType.removed, columnName: 'completed'),
          ],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      // Temp table should not exist.
      expect(introspector.tableExists('_fd_rebuild_todos'), isFalse);
    });

    test('re-enables foreign keys after rebuild', () {
      createInitialTable();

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

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final fk = db.select('PRAGMA foreign_keys');
      expect(fk.first.columnAt(0), 1);
    });

    test('adds new column during rebuild', () {
      createInitialTable();
      insertRow('1', 'Task 1', 0, 5);

      // Add 'description' column while removing 'priority'.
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
          const ColumnDefinition(
            name: 'completed',
            dartName: 'completed',
            sqliteType: SqliteType.integer,
          ),
          const ColumnDefinition(
            name: 'description',
            dartName: 'description',
            sqliteType: SqliteType.text,
            nullable: true,
          ),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [
            ColumnDiff(type: ColumnDiffType.removed, columnName: 'priority'),
            ColumnDiff(type: ColumnDiffType.added, columnName: 'description'),
          ],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final rows = db.select('SELECT * FROM todos');
      expect(rows.length, 1);
      expect(rows[0]['title'], 'Task 1');
      expect(rows[0]['description'], isNull);
    });

    test('handles foreign key column in schema', () {
      db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, name TEXT)');
      db.execute(
        'CREATE TABLE tasks ('
        'id TEXT PRIMARY KEY, '
        'user_id TEXT, '
        '_created_at INTEGER, _updated_at INTEGER, _deleted_at INTEGER, _last_synced_at INTEGER'
        ')',
      );

      final schema = _TestSchema(
        modelName: 'Task',
        tableName: 'tasks',
        columns: [
          const ColumnDefinition(
            name: 'id',
            dartName: 'id',
            sqliteType: SqliteType.text,
            isPrimaryKey: true,
          ),
          const ColumnDefinition(
            name: 'user_id',
            dartName: 'userId',
            sqliteType: SqliteType.text,
            nullable: true,
            foreignKeyTable: 'users',
            foreignKeyColumn: 'id',
          ),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'tasks',
          columnDiffs: [],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'user_id',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      expect(introspector.tableExists('tasks'), isTrue);
    });

    test('handles default value in new schema', () {
      createInitialTable();
      insertRow('1', 'Task 1', 0, 5);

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
          const ColumnDefinition(
            name: 'completed',
            dartName: 'completed',
            sqliteType: SqliteType.integer,
            defaultValue: 0,
          ),
          const ColumnDefinition(
            name: 'priority',
            dartName: 'priority',
            sqliteType: SqliteType.integer,
            nullable: true,
          ),
        ],
      );

      rebuilder.rebuild(
        schema: schema,
        diff: const SchemaDiff(
          tableName: 'todos',
          columnDiffs: [],
          indexDiffs: [],
        ),
        actualColumnNames: [
          'id',
          'title',
          'completed',
          'priority',
          '_created_at',
          '_updated_at',
          '_deleted_at',
          '_last_synced_at',
        ],
      );

      final columns = introspector.getTableColumns('todos');
      final completed = columns.firstWhere((c) => c.name == 'completed');
      expect(completed.defaultValue, '0');
    });
  });
}
