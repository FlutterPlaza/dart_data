import '../model/sync_model_base.dart';
import 'migration.dart';

/// Metadata columns auto-added by SqliteStorage. These are never reported as
/// "removed" when comparing desired vs actual schemas.
const _metaColumnNames = {
  '_created_at',
  '_updated_at',
  '_deleted_at',
  '_last_synced_at',
};

/// Compares a desired [ModelSchema] against an [ActualTableSchema] from the
/// database and produces a [SchemaDiff] describing the changes needed.
class SchemaDiffer {
  const SchemaDiffer();

  /// Compute the diff between desired schema and actual table schema.
  /// If [actual] is null, this is a new table.
  SchemaDiff diff(ModelSchema<dynamic> desired, ActualTableSchema? actual) {
    if (actual == null) {
      return SchemaDiff(
        tableName: desired.tableName,
        columnDiffs: const [],
        indexDiffs: const [],
        isNewTable: true,
      );
    }

    return SchemaDiff(
      tableName: desired.tableName,
      columnDiffs: _diffColumns(desired, actual),
      indexDiffs: _diffIndexes(desired, actual),
    );
  }

  List<ColumnDiff> _diffColumns(
    ModelSchema<dynamic> desired,
    ActualTableSchema actual,
  ) {
    final diffs = <ColumnDiff>[];
    final actualByName = {for (final c in actual.columns) c.name: c};

    // All desired columns (from ModelSchema) plus metadata columns.
    final desiredNames = <String>{
      for (final c in desired.columns) c.name,
      ..._metaColumnNames,
    };

    // Check for added / modified columns.
    for (final col in desired.columns) {
      final act = actualByName[col.name];
      if (act == null) {
        diffs.add(
          ColumnDiff(
            type: ColumnDiffType.added,
            columnName: col.name,
            desired: col,
          ),
        );
        continue;
      }

      // Type change?
      if (act.type != col.sqliteType.sql) {
        diffs.add(
          ColumnDiff(
            type: ColumnDiffType.typeChanged,
            columnName: col.name,
            desired: col,
            actual: act,
          ),
        );
      }

      // Nullability change?
      // In SQLite, primary key columns have notnull=0 in PRAGMA table_info
      // but are effectively NOT NULL. Skip nullability check for PKs.
      if (!col.isPrimaryKey && !act.isPrimaryKey) {
        final desiredNotNull = !col.nullable;
        if (act.notNull != desiredNotNull) {
          diffs.add(
            ColumnDiff(
              type: ColumnDiffType.nullabilityChanged,
              columnName: col.name,
              desired: col,
              actual: act,
            ),
          );
        }
      }

      // Default value change?
      final desiredDefault = _normalizeDefault(col.defaultValue);
      final actualDefault = act.defaultValue;
      if (desiredDefault != actualDefault) {
        diffs.add(
          ColumnDiff(
            type: ColumnDiffType.defaultChanged,
            columnName: col.name,
            desired: col,
            actual: act,
          ),
        );
      }
    }

    // Check for removed columns (actual columns not in desired, ignoring meta).
    for (final act in actual.columns) {
      if (!desiredNames.contains(act.name) &&
          !_metaColumnNames.contains(act.name)) {
        diffs.add(
          ColumnDiff(
            type: ColumnDiffType.removed,
            columnName: act.name,
            actual: act,
          ),
        );
      }
    }

    return diffs;
  }

  List<IndexDiff> _diffIndexes(
    ModelSchema<dynamic> desired,
    ActualTableSchema actual,
  ) {
    final diffs = <IndexDiff>[];
    final actualByName = {for (final i in actual.indexes) i.name: i};
    final desiredNames = <String>{};

    for (final idx in desired.indexes) {
      desiredNames.add(idx.name);
      final act = actualByName[idx.name];

      if (act == null) {
        diffs.add(
          IndexDiff(
            type: IndexDiffType.added,
            indexName: idx.name,
            desired: idx,
          ),
        );
        continue;
      }

      // Check for modifications (different columns or uniqueness).
      if (act.unique != idx.unique || !_listEq(act.columns, idx.columns)) {
        diffs.add(
          IndexDiff(
            type: IndexDiffType.modified,
            indexName: idx.name,
            desired: idx,
            actual: act,
          ),
        );
      }
    }

    // Removed indexes.
    for (final act in actual.indexes) {
      if (!desiredNames.contains(act.name)) {
        diffs.add(
          IndexDiff(
            type: IndexDiffType.removed,
            indexName: act.name,
            actual: act,
          ),
        );
      }
    }

    return diffs;
  }

  /// Normalize a Dart default value to the string form that SQLite stores.
  String? _normalizeDefault(dynamic value) {
    if (value == null) return null;
    if (value is String) return "'$value'";
    return value.toString();
  }

  bool _listEq(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
