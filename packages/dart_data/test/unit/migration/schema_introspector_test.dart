import 'package:dart_data/src/migration/schema_introspector.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Database db;
  late SchemaIntrospector introspector;

  setUp(() {
    db = sqlite3.open(':memory:');
    introspector = SchemaIntrospector(db);
  });

  tearDown(() {
    db.dispose();
  });

  group('SchemaIntrospector', () {
    group('getUserVersion / setUserVersion', () {
      test('defaults to 0 for new database', () {
        expect(introspector.getUserVersion(), 0);
      });

      test('sets and gets user version', () {
        introspector.setUserVersion(5);
        expect(introspector.getUserVersion(), 5);
      });

      test('overwrites previous version', () {
        introspector.setUserVersion(3);
        introspector.setUserVersion(7);
        expect(introspector.getUserVersion(), 7);
      });
    });

    group('getTableNames', () {
      test('returns empty list for empty database', () {
        expect(introspector.getTableNames(), isEmpty);
      });

      test('returns user table names', () {
        db.execute('CREATE TABLE todos (id TEXT PRIMARY KEY)');
        db.execute('CREATE TABLE users (id TEXT PRIMARY KEY)');
        final names = introspector.getTableNames();
        expect(names, containsAll(['todos', 'users']));
        expect(names.length, 2);
      });

      test('excludes sqlite internal tables', () {
        db.execute('CREATE TABLE todos (id TEXT PRIMARY KEY)');
        final names = introspector.getTableNames();
        expect(names, ['todos']);
        expect(names.any((n) => n.startsWith('sqlite_')), isFalse);
      });
    });

    group('tableExists', () {
      test('returns false for non-existent table', () {
        expect(introspector.tableExists('todos'), isFalse);
      });

      test('returns true for existing table', () {
        db.execute('CREATE TABLE todos (id TEXT PRIMARY KEY)');
        expect(introspector.tableExists('todos'), isTrue);
      });
    });

    group('getTableColumns', () {
      test('returns columns with correct types', () {
        db.execute(
          'CREATE TABLE todos ('
          'id TEXT PRIMARY KEY, '
          'title TEXT NOT NULL, '
          'completed INTEGER NOT NULL DEFAULT 0, '
          'due_date INTEGER, '
          'score REAL'
          ')',
        );

        final columns = introspector.getTableColumns('todos');
        expect(columns.length, 5);

        final id = columns.firstWhere((c) => c.name == 'id');
        expect(id.type, 'TEXT');
        expect(id.isPrimaryKey, isTrue);
        expect(id.notNull, isFalse); // SQLite PKs are nullable by default

        final title = columns.firstWhere((c) => c.name == 'title');
        expect(title.type, 'TEXT');
        expect(title.notNull, isTrue);
        expect(title.isPrimaryKey, isFalse);

        final completed = columns.firstWhere((c) => c.name == 'completed');
        expect(completed.type, 'INTEGER');
        expect(completed.notNull, isTrue);
        expect(completed.defaultValue, '0');

        final dueDate = columns.firstWhere((c) => c.name == 'due_date');
        expect(dueDate.type, 'INTEGER');
        expect(dueDate.notNull, isFalse);
        expect(dueDate.defaultValue, isNull);

        final score = columns.firstWhere((c) => c.name == 'score');
        expect(score.type, 'REAL');
      });

      test('returns columns in cid order', () {
        db.execute('CREATE TABLE t (a TEXT, b INTEGER, c REAL)');
        final columns = introspector.getTableColumns('t');
        expect(columns[0].cid, 0);
        expect(columns[0].name, 'a');
        expect(columns[1].cid, 1);
        expect(columns[1].name, 'b');
        expect(columns[2].cid, 2);
        expect(columns[2].name, 'c');
      });
    });

    group('getTableIndexes', () {
      test('returns empty list for table with no indexes', () {
        db.execute('CREATE TABLE t (id TEXT PRIMARY KEY, name TEXT)');
        final indexes = introspector.getTableIndexes('t');
        expect(indexes, isEmpty);
      });

      test('returns user-created indexes', () {
        db.execute('CREATE TABLE todos (id TEXT PRIMARY KEY, title TEXT)');
        db.execute('CREATE INDEX idx_title ON todos (title)');

        final indexes = introspector.getTableIndexes('todos');
        expect(indexes.length, 1);
        expect(indexes[0].name, 'idx_title');
        expect(indexes[0].unique, isFalse);
        expect(indexes[0].columns, ['title']);
      });

      test('reports unique indexes', () {
        db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, email TEXT)');
        db.execute('CREATE UNIQUE INDEX idx_email ON users (email)');

        final indexes = introspector.getTableIndexes('users');
        expect(indexes.length, 1);
        expect(indexes[0].unique, isTrue);
      });

      test('handles multi-column indexes', () {
        db.execute('CREATE TABLE t (a TEXT, b TEXT, c TEXT)');
        db.execute('CREATE INDEX idx_ab ON t (a, b)');

        final indexes = introspector.getTableIndexes('t');
        expect(indexes.length, 1);
        expect(indexes[0].columns, ['a', 'b']);
      });

      test('excludes sqlite_autoindex entries', () {
        db.execute('CREATE TABLE t (id TEXT PRIMARY KEY, email TEXT UNIQUE)');
        final indexes = introspector.getTableIndexes('t');
        // UNIQUE column creates sqlite_autoindex_ which should be excluded
        expect(
          indexes.every((i) => !i.name.startsWith('sqlite_autoindex_')),
          isTrue,
        );
      });
    });

    group('introspectTable', () {
      test('returns null for non-existent table', () {
        expect(introspector.introspectTable('nope'), isNull);
      });

      test('returns full schema for existing table', () {
        db.execute(
          'CREATE TABLE todos ('
          'id TEXT PRIMARY KEY, '
          'title TEXT NOT NULL'
          ')',
        );
        db.execute('CREATE INDEX idx_title ON todos (title)');

        final schema = introspector.introspectTable('todos');
        expect(schema, isNotNull);
        expect(schema!.tableName, 'todos');
        expect(schema.columns.length, 2);
        expect(schema.indexes.length, 1);
      });
    });

    group('SQLite version', () {
      test('getSqliteVersion returns non-empty string', () {
        final version = introspector.getSqliteVersion();
        expect(version, isNotEmpty);
        expect(version.contains('.'), isTrue);
      });

      test('getSqliteVersionNumber returns positive integer', () {
        final versionNum = introspector.getSqliteVersionNumber();
        expect(versionNum, greaterThan(0));
      });

      test('supportsDropColumn returns bool', () {
        // Modern SQLite should support it
        expect(introspector.supportsDropColumn(), isA<bool>());
      });
    });
  });
}
