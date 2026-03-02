import 'package:sqlite3/sqlite3.dart';
import '../model/sync_model_base.dart';

// ---------------------------------------------------------------------------
// Actual DB schema types (from PRAGMA introspection)
// ---------------------------------------------------------------------------

/// Represents a column as reported by `PRAGMA table_info`.
class ActualColumn {
  final int cid;
  final String name;
  final String type;
  final bool notNull;
  final String? defaultValue;
  final bool isPrimaryKey;

  const ActualColumn({
    required this.cid,
    required this.name,
    required this.type,
    required this.notNull,
    this.defaultValue,
    required this.isPrimaryKey,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ActualColumn &&
          name == other.name &&
          type == other.type &&
          notNull == other.notNull &&
          defaultValue == other.defaultValue &&
          isPrimaryKey == other.isPrimaryKey;

  @override
  int get hashCode =>
      Object.hash(name, type, notNull, defaultValue, isPrimaryKey);

  @override
  String toString() =>
      'ActualColumn(cid: $cid, name: $name, type: $type, notNull: $notNull, '
      'default: $defaultValue, pk: $isPrimaryKey)';
}

/// Represents an index as reported by `PRAGMA index_list` + `PRAGMA index_info`.
class ActualIndex {
  final String name;
  final bool unique;
  final List<String> columns;

  const ActualIndex({
    required this.name,
    required this.unique,
    required this.columns,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ActualIndex &&
          name == other.name &&
          unique == other.unique &&
          _listEquals(columns, other.columns);

  @override
  int get hashCode => Object.hash(name, unique, Object.hashAll(columns));

  @override
  String toString() =>
      'ActualIndex(name: $name, unique: $unique, columns: $columns)';
}

/// The full schema of a table as it exists in the database.
class ActualTableSchema {
  final String tableName;
  final List<ActualColumn> columns;
  final List<ActualIndex> indexes;

  const ActualTableSchema({
    required this.tableName,
    required this.columns,
    required this.indexes,
  });

  @override
  String toString() =>
      'ActualTableSchema($tableName, ${columns.length} cols, ${indexes.length} idx)';
}

// ---------------------------------------------------------------------------
// Diff types
// ---------------------------------------------------------------------------

enum ColumnDiffType {
  added,
  removed,
  typeChanged,
  nullabilityChanged,
  defaultChanged,
}

/// Describes a single column difference between desired and actual schema.
class ColumnDiff {
  final ColumnDiffType type;
  final String columnName;
  final ColumnDefinition? desired;
  final ActualColumn? actual;

  const ColumnDiff({
    required this.type,
    required this.columnName,
    this.desired,
    this.actual,
  });

  @override
  String toString() => 'ColumnDiff($type, $columnName)';
}

enum IndexDiffType { added, removed, modified }

/// Describes a single index difference between desired and actual schema.
class IndexDiff {
  final IndexDiffType type;
  final String indexName;
  final IndexDefinition? desired;
  final ActualIndex? actual;

  const IndexDiff({
    required this.type,
    required this.indexName,
    this.desired,
    this.actual,
  });

  @override
  String toString() => 'IndexDiff($type, $indexName)';
}

/// The complete diff between the desired schema (from [ModelSchema])
/// and the actual schema in the database.
class SchemaDiff {
  final String tableName;
  final List<ColumnDiff> columnDiffs;
  final List<IndexDiff> indexDiffs;
  final bool isNewTable;

  const SchemaDiff({
    required this.tableName,
    required this.columnDiffs,
    required this.indexDiffs,
    this.isNewTable = false,
  });

  /// Whether this diff requires the SQLite table-rebuild pattern
  /// (column removal, type change, or nullability change).
  bool get requiresRebuild => columnDiffs.any(
    (d) =>
        d.type == ColumnDiffType.removed ||
        d.type == ColumnDiffType.typeChanged ||
        d.type == ColumnDiffType.nullabilityChanged,
  );

  /// Whether there are no differences.
  bool get isEmpty => columnDiffs.isEmpty && indexDiffs.isEmpty && !isNewTable;

  @override
  String toString() =>
      'SchemaDiff($tableName, ${columnDiffs.length} col diffs, '
      '${indexDiffs.length} idx diffs, new: $isNewTable)';
}

// ---------------------------------------------------------------------------
// Migration step & config
// ---------------------------------------------------------------------------

/// A user-defined migration step that runs at a specific version.
class MigrationStep {
  final int version;
  final String description;
  final Future<void> Function(Database db) up;

  const MigrationStep({
    required this.version,
    required this.description,
    required this.up,
  });

  @override
  String toString() => 'MigrationStep(v$version: $description)';
}

/// Configuration for the migration engine.
class MigrationConfig {
  /// Target schema version. If null, auto-detected from migration steps.
  final int? schemaVersion;

  /// Whether to auto-apply detected schema changes (default: true).
  final bool autoMigrate;

  /// User-defined custom migration steps, ordered by version.
  final List<MigrationStep> migrations;

  /// Called before migration; return false to abort.
  final Future<bool> Function(int fromVersion, int toVersion)? onBeforeMigrate;

  /// Called after successful migration.
  final Future<void> Function(int fromVersion, int toVersion)? onAfterMigrate;

  const MigrationConfig({
    this.schemaVersion,
    this.autoMigrate = true,
    this.migrations = const [],
    this.onBeforeMigrate,
    this.onAfterMigrate,
  });
}

// ---------------------------------------------------------------------------
// Migration result & record
// ---------------------------------------------------------------------------

/// Result of a migration run.
class MigrationResult {
  final int fromVersion;
  final int toVersion;
  final int autoMigrationsApplied;
  final int customMigrationsApplied;
  final List<SchemaDiff> appliedDiffs;
  final bool isFirstRun;

  const MigrationResult({
    required this.fromVersion,
    required this.toVersion,
    this.autoMigrationsApplied = 0,
    this.customMigrationsApplied = 0,
    this.appliedDiffs = const [],
    this.isFirstRun = false,
  });

  @override
  String toString() =>
      'MigrationResult(v$fromVersion→v$toVersion, auto: $autoMigrationsApplied, '
      'custom: $customMigrationsApplied, firstRun: $isFirstRun)';
}

/// A record stored in the `_fd_migrations` table.
class MigrationRecord {
  final int version;
  final DateTime appliedAt;
  final String description;
  final String checksum;

  const MigrationRecord({
    required this.version,
    required this.appliedAt,
    required this.description,
    required this.checksum,
  });

  @override
  String toString() => 'MigrationRecord(v$version, $description)';
}

// ---------------------------------------------------------------------------
// Exception
// ---------------------------------------------------------------------------

/// Thrown when a migration fails.
class MigrationException implements Exception {
  final String message;
  final int? failedVersion;
  final Object? cause;

  const MigrationException(this.message, {this.failedVersion, this.cause});

  @override
  String toString() {
    final ver = failedVersion != null ? ' (v$failedVersion)' : '';
    final c = cause != null ? ': $cause' : '';
    return 'MigrationException: $message$ver$c';
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
