import 'package:sqlite3/sqlite3.dart';
import 'migration.dart';

/// Reads the actual database schema using SQLite PRAGMAs.
class SchemaIntrospector {
  final Database db;

  const SchemaIntrospector(this.db);

  /// Returns the current `PRAGMA user_version` value.
  int getUserVersion() {
    final result = db.select('PRAGMA user_version');
    return result.first.columnAt(0) as int;
  }

  /// Sets the `PRAGMA user_version` value.
  void setUserVersion(int version) {
    db.execute('PRAGMA user_version = $version');
  }

  /// Returns all user table names (excludes internal SQLite tables).
  List<String> getTableNames() {
    final result = db.select(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name NOT LIKE 'sqlite_%'",
    );
    return result.map((row) => row['name'] as String).toList();
  }

  /// Returns whether a table exists in the database.
  bool tableExists(String tableName) {
    final result = db.select(
      "SELECT count(*) as c FROM sqlite_master WHERE type='table' AND name=?",
      [tableName],
    );
    return (result.first['c'] as int) > 0;
  }

  /// Introspects a single table, returning its actual schema.
  /// Returns null if the table does not exist.
  ActualTableSchema? introspectTable(String tableName) {
    if (!tableExists(tableName)) return null;
    return ActualTableSchema(
      tableName: tableName,
      columns: getTableColumns(tableName),
      indexes: getTableIndexes(tableName),
    );
  }

  /// Returns column info for [tableName] via `PRAGMA table_info`.
  List<ActualColumn> getTableColumns(String tableName) {
    final result = db.select('PRAGMA table_info($tableName)');
    return result.map((row) {
      return ActualColumn(
        cid: row['cid'] as int,
        name: row['name'] as String,
        type: (row['type'] as String).toUpperCase(),
        notNull: (row['notnull'] as int) != 0,
        defaultValue: row['dflt_value'] as String?,
        isPrimaryKey: (row['pk'] as int) != 0,
      );
    }).toList();
  }

  /// Returns index info for [tableName] via `PRAGMA index_list` + `PRAGMA index_info`.
  List<ActualIndex> getTableIndexes(String tableName) {
    final indexList = db.select('PRAGMA index_list($tableName)');
    final indexes = <ActualIndex>[];

    for (final idx in indexList) {
      final indexName = idx['name'] as String;
      // Skip auto-generated indexes (sqlite_autoindex_*)
      if (indexName.startsWith('sqlite_autoindex_')) continue;

      final unique = (idx['unique'] as int) != 0;
      final indexInfo = db.select('PRAGMA index_info($indexName)');
      final columns = indexInfo.map((col) => col['name'] as String).toList();

      indexes.add(
        ActualIndex(name: indexName, unique: unique, columns: columns),
      );
    }

    return indexes;
  }

  /// Returns the SQLite version string (e.g. "3.39.0").
  String getSqliteVersion() {
    final result = db.select('SELECT sqlite_version() as v');
    return result.first['v'] as String;
  }

  /// Returns the SQLite version as a comparable integer (e.g. 3039000 for 3.39.0).
  int getSqliteVersionNumber() {
    final version = getSqliteVersion();
    final parts = version.split('.');
    if (parts.length < 3) return 0;
    return int.parse(parts[0]) * 1000000 +
        int.parse(parts[1]) * 1000 +
        int.parse(parts[2]);
  }

  /// Whether the SQLite version supports `ALTER TABLE DROP COLUMN` (3.35.0+).
  bool supportsDropColumn() {
    return getSqliteVersionNumber() >= 3035000;
  }
}
