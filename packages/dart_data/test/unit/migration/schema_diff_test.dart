import 'package:dart_data/src/migration/migration.dart';
import 'package:dart_data/src/migration/schema_diff.dart';
import 'package:dart_data/src/model/field_types.dart';
import 'package:dart_data/src/model/sync_model_base.dart';
import 'package:test/test.dart';

/// Minimal schema for testing.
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
  const differ = SchemaDiffer();

  group('SchemaDiffer', () {
    group('new table', () {
      test('detects new table when actual is null', () {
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
        final diff = differ.diff(schema, null);
        expect(diff.isNewTable, isTrue);
        expect(diff.isEmpty, isFalse);
        expect(diff.columnDiffs, isEmpty);
        expect(diff.indexDiffs, isEmpty);
      });
    });

    group('no changes', () {
      test('returns empty diff when schemas match', () {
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
          indexes: [
            const IndexDefinition(name: 'idx_title', columns: ['title']),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: 'title',
              type: 'TEXT',
              notNull: true,
              isPrimaryKey: false,
            ),
            // Metadata columns
            ActualColumn(
              cid: 2,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 5,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [
            ActualIndex(
              name: 'idx_title',
              unique: false,
              columns: ['title'],
            ),
          ],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.isEmpty, isTrue);
        expect(diff.requiresRebuild, isFalse);
      });
    });

    group('column diffs', () {
      test('detects added column', () {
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
              name: 'priority',
              dartName: 'priority',
              sqliteType: SqliteType.integer,
            ),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: 'title',
              type: 'TEXT',
              notNull: true,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 5,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.columnDiffs.length, 1);
        expect(diff.columnDiffs[0].type, ColumnDiffType.added);
        expect(diff.columnDiffs[0].columnName, 'priority');
        expect(diff.requiresRebuild, isFalse);
      });

      test('detects removed column', () {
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

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: 'old_col',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 5,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.columnDiffs.length, 1);
        expect(diff.columnDiffs[0].type, ColumnDiffType.removed);
        expect(diff.columnDiffs[0].columnName, 'old_col');
        expect(diff.requiresRebuild, isTrue);
      });

      test('detects type change', () {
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
              name: 'score',
              dartName: 'score',
              sqliteType: SqliteType.real,
            ),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: 'score',
              type: 'INTEGER',
              notNull: true,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 5,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        final typeChanged = diff.columnDiffs
            .where((d) => d.type == ColumnDiffType.typeChanged)
            .toList();
        expect(typeChanged.length, 1);
        expect(typeChanged[0].columnName, 'score');
        expect(diff.requiresRebuild, isTrue);
      });

      test('detects nullability change', () {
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
              nullable: true,
            ),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: 'title',
              type: 'TEXT',
              notNull: true,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 5,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        final nullChanged = diff.columnDiffs
            .where((d) => d.type == ColumnDiffType.nullabilityChanged)
            .toList();
        expect(nullChanged.length, 1);
        expect(nullChanged[0].columnName, 'title');
        expect(diff.requiresRebuild, isTrue);
      });

      test('detects default value change', () {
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
              name: 'priority',
              dartName: 'priority',
              sqliteType: SqliteType.integer,
              defaultValue: 5,
            ),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: 'priority',
              type: 'INTEGER',
              notNull: true,
              isPrimaryKey: false,
              defaultValue: '0',
            ),
            ActualColumn(
              cid: 2,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 5,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        final defaultChanged = diff.columnDiffs
            .where((d) => d.type == ColumnDiffType.defaultChanged)
            .toList();
        expect(defaultChanged.length, 1);
        expect(defaultChanged[0].columnName, 'priority');
      });

      test('does not report metadata columns as removed', () {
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

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.isEmpty, isTrue);
      });

      test('skips nullability check for primary key columns', () {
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

        // In SQLite, PKs have notnull=0 in PRAGMA table_info
        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.isEmpty, isTrue);
      });

      test('detects multiple column changes at once', () {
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
              name: 'new_col',
              dartName: 'newCol',
              sqliteType: SqliteType.text,
              nullable: true,
            ),
            const ColumnDefinition(
              name: 'score',
              dartName: 'score',
              sqliteType: SqliteType.real,
            ),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: 'score',
              type: 'INTEGER',
              notNull: true,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: 'old_col',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 5,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 6,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.columnDiffs.length, greaterThanOrEqualTo(3));
        final types = diff.columnDiffs.map((d) => d.type).toSet();
        expect(types, contains(ColumnDiffType.added));
        expect(types, contains(ColumnDiffType.removed));
        expect(types, contains(ColumnDiffType.typeChanged));
      });
    });

    group('index diffs', () {
      test('detects added index', () {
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
          indexes: [
            const IndexDefinition(name: 'idx_title', columns: ['title']),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.indexDiffs.length, 1);
        expect(diff.indexDiffs[0].type, IndexDiffType.added);
        expect(diff.indexDiffs[0].indexName, 'idx_title');
      });

      test('detects removed index', () {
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

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [
            ActualIndex(
              name: 'idx_old',
              unique: false,
              columns: ['old_col'],
            ),
          ],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.indexDiffs.length, 1);
        expect(diff.indexDiffs[0].type, IndexDiffType.removed);
        expect(diff.indexDiffs[0].indexName, 'idx_old');
      });

      test('detects modified index (columns changed)', () {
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
          indexes: [
            const IndexDefinition(name: 'idx_combo', columns: ['a', 'b', 'c']),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [
            ActualIndex(
              name: 'idx_combo',
              unique: false,
              columns: ['a', 'b'],
            ),
          ],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.indexDiffs.length, 1);
        expect(diff.indexDiffs[0].type, IndexDiffType.modified);
      });

      test('detects modified index (uniqueness changed)', () {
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
          indexes: [
            const IndexDefinition(
              name: 'idx_email',
              columns: ['email'],
              unique: true,
            ),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [
            ActualIndex(
              name: 'idx_email',
              unique: false,
              columns: ['email'],
            ),
          ],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.indexDiffs.length, 1);
        expect(diff.indexDiffs[0].type, IndexDiffType.modified);
      });

      test('no diff when indexes match', () {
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
          indexes: [
            const IndexDefinition(name: 'idx_title', columns: ['title']),
          ],
        );

        const actual = ActualTableSchema(
          tableName: 'todos',
          columns: [
            ActualColumn(
              cid: 0,
              name: 'id',
              type: 'TEXT',
              notNull: false,
              isPrimaryKey: true,
            ),
            ActualColumn(
              cid: 1,
              name: '_created_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 2,
              name: '_updated_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 3,
              name: '_deleted_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
            ActualColumn(
              cid: 4,
              name: '_last_synced_at',
              type: 'INTEGER',
              notNull: false,
              isPrimaryKey: false,
            ),
          ],
          indexes: [
            ActualIndex(
              name: 'idx_title',
              unique: false,
              columns: ['title'],
            ),
          ],
        );

        final diff = differ.diff(schema, actual);
        expect(diff.indexDiffs, isEmpty);
      });
    });

    group('SchemaDiff properties', () {
      test('requiresRebuild is true for removed columns', () {
        const diff = SchemaDiff(
          tableName: 'test',
          columnDiffs: [
            ColumnDiff(type: ColumnDiffType.removed, columnName: 'old'),
          ],
          indexDiffs: [],
        );
        expect(diff.requiresRebuild, isTrue);
      });

      test('requiresRebuild is true for type changes', () {
        const diff = SchemaDiff(
          tableName: 'test',
          columnDiffs: [
            ColumnDiff(
              type: ColumnDiffType.typeChanged,
              columnName: 'col',
            ),
          ],
          indexDiffs: [],
        );
        expect(diff.requiresRebuild, isTrue);
      });

      test('requiresRebuild is true for nullability changes', () {
        const diff = SchemaDiff(
          tableName: 'test',
          columnDiffs: [
            ColumnDiff(
              type: ColumnDiffType.nullabilityChanged,
              columnName: 'col',
            ),
          ],
          indexDiffs: [],
        );
        expect(diff.requiresRebuild, isTrue);
      });

      test('requiresRebuild is false for only added columns', () {
        const diff = SchemaDiff(
          tableName: 'test',
          columnDiffs: [
            ColumnDiff(type: ColumnDiffType.added, columnName: 'new'),
          ],
          indexDiffs: [],
        );
        expect(diff.requiresRebuild, isFalse);
      });

      test('isEmpty is true when no diffs and not new', () {
        const diff = SchemaDiff(
          tableName: 'test',
          columnDiffs: [],
          indexDiffs: [],
        );
        expect(diff.isEmpty, isTrue);
      });
    });
  });
}
