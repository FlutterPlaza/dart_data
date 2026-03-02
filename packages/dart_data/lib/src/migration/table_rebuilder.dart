import 'package:sqlite3/sqlite3.dart';
import '../model/sync_model_base.dart';
import 'migration.dart';

/// Metadata columns automatically added to every model table.
const _metaColumnNames = [
  '_created_at',
  '_updated_at',
  '_deleted_at',
  '_last_synced_at',
];

/// Performs the SQLite table-rebuild pattern for destructive schema changes
/// (column removal, type change, nullability change).
///
/// The rebuild pattern:
/// 1. PRAGMA foreign_keys=OFF
/// 2. Create temp table `_fd_rebuild_{name}` with desired schema
/// 3. INSERT INTO _fd_rebuild_{name} SELECT {common_columns} FROM {name}
/// 4. DROP TABLE {name}
/// 5. ALTER TABLE _fd_rebuild_{name} RENAME TO {name}
/// 6. Recreate indexes
/// 7. PRAGMA foreign_key_check({name})
/// 8. PRAGMA foreign_keys=ON
class TableRebuilder {
  final Database db;

  const TableRebuilder(this.db);

  /// Rebuilds a table to match the desired [schema].
  /// The [diff] describes the changes. The [actualColumns] are the existing
  /// column names for data migration.
  void rebuild({
    required ModelSchema<dynamic> schema,
    required SchemaDiff diff,
    required List<String> actualColumnNames,
  }) {
    final tableName = schema.tableName;
    final tempName = '_fd_rebuild_$tableName';

    // 1. Disable foreign keys during rebuild.
    db.execute('PRAGMA foreign_keys=OFF');

    try {
      // 2. Create temp table with desired schema.
      _createTable(tempName, schema);

      // 3. Copy data from old table to new, using common columns.
      final desiredNames = <String>{
        for (final col in schema.columns) col.name,
        ..._metaColumnNames,
      };
      final commonColumns = actualColumnNames
          .where((name) => desiredNames.contains(name))
          .toList();

      if (commonColumns.isNotEmpty) {
        final cols = commonColumns.join(', ');
        db.execute(
          'INSERT INTO $tempName ($cols) SELECT $cols FROM $tableName',
        );
      }

      // 4. Drop old table.
      db.execute('DROP TABLE $tableName');

      // 5. Rename temp to original name.
      db.execute('ALTER TABLE $tempName RENAME TO $tableName');

      // 6. Recreate indexes.
      for (final idx in schema.indexes) {
        final unique = idx.unique ? 'UNIQUE ' : '';
        final cols = idx.columns.join(', ');
        db.execute(
          'CREATE ${unique}INDEX IF NOT EXISTS ${idx.name} '
          'ON $tableName ($cols)',
        );
      }

      // 7. Check foreign key integrity.
      db.execute('PRAGMA foreign_key_check($tableName)');
    } finally {
      // 8. Re-enable foreign keys.
      db.execute('PRAGMA foreign_keys=ON');
    }
  }

  /// Creates a table from a [ModelSchema].
  void _createTable(String tableName, ModelSchema<dynamic> schema) {
    final columnDefs = <String>[];

    for (final col in schema.columns) {
      final buf = StringBuffer()
        ..write(col.name)
        ..write(' ')
        ..write(col.sqliteType.sql);

      if (col.isPrimaryKey) {
        buf.write(' PRIMARY KEY');
      }
      if (!col.nullable && !col.isPrimaryKey) {
        buf.write(' NOT NULL');
      }
      if (col.defaultValue != null) {
        buf.write(' DEFAULT ${_sqlLiteral(col.defaultValue)}');
      }
      if (col.foreignKeyTable != null && col.foreignKeyColumn != null) {
        buf.write(
          ' REFERENCES ${col.foreignKeyTable}(${col.foreignKeyColumn})',
        );
      }

      columnDefs.add(buf.toString());
    }

    // Add metadata columns.
    for (final meta in _metaColumnNames) {
      columnDefs.add('$meta INTEGER');
    }

    db.execute('CREATE TABLE $tableName (${columnDefs.join(', ')})');
  }

  String _sqlLiteral(dynamic value) {
    if (value == null) return 'NULL';
    if (value is String) return "'${value.replaceAll("'", "''")}'";
    return value.toString();
  }
}
