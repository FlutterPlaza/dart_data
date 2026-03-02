import 'package:sqlite3/sqlite3.dart';
import '../model/field_types.dart';
import '../model/sync_model_base.dart';
import 'migration.dart';
import 'schema_diff.dart';
import 'schema_introspector.dart';
import 'table_rebuilder.dart';

/// Metadata columns automatically added to every model table.
const _metaColumnNames = [
  '_created_at',
  '_updated_at',
  '_deleted_at',
  '_last_synced_at',
];

/// Orchestrates schema migrations: version tracking, auto-migration,
/// custom migration steps, and history recording.
class MigrationEngine {
  final Database db;
  final SchemaIntrospector _introspector;
  final SchemaDiffer _differ;
  final TableRebuilder _rebuilder;

  MigrationEngine(this.db)
    : _introspector = SchemaIntrospector(db),
      _differ = const SchemaDiffer(),
      _rebuilder = TableRebuilder(db);

  /// For testing: inject dependencies.
  MigrationEngine.withDeps(
    this.db,
    this._introspector,
    this._differ,
    this._rebuilder,
  );

  /// Run the full migration flow.
  Future<MigrationResult> migrate(
    List<ModelSchema<dynamic>> schemas,
    MigrationConfig config,
  ) async {
    final currentVersion = _introspector.getUserVersion();
    final targetVersion = _computeTargetVersion(currentVersion, config);

    // Ensure migrations history table exists.
    _ensureMigrationsTable();

    final existingTables = _introspector.getTableNames();
    final isFreshDb =
        currentVersion == 0 &&
        existingTables.where((t) => t != '_fd_migrations').isEmpty;

    // Call onBeforeMigrate callback.
    if (config.onBeforeMigrate != null && currentVersion != targetVersion) {
      final proceed = await config.onBeforeMigrate!(
        currentVersion,
        targetVersion,
      );
      if (!proceed) {
        return MigrationResult(
          fromVersion: currentVersion,
          toVersion: currentVersion,
          isFirstRun: isFreshDb,
        );
      }
    }

    var autoCount = 0;
    var customCount = 0;
    final appliedDiffs = <SchemaDiff>[];

    if (isFreshDb) {
      // Fresh database: create all tables, set version, done.
      for (final schema in schemas) {
        _createTable(schema);
      }
      _introspector.setUserVersion(targetVersion);
      _recordMigration(
        targetVersion,
        'Initial schema creation',
        _computeChecksum(schemas),
      );

      if (config.onAfterMigrate != null) {
        await config.onAfterMigrate!(0, targetVersion);
      }

      return MigrationResult(
        fromVersion: 0,
        toVersion: targetVersion,
        autoMigrationsApplied: schemas.length,
        isFirstRun: true,
      );
    }

    // Existing database: auto-migrate schema changes.
    if (config.autoMigrate) {
      for (final schema in schemas) {
        final actual = _introspector.introspectTable(schema.tableName);
        final diff = _differ.diff(schema, actual);

        if (diff.isEmpty) continue;

        try {
          _applySchemaDiff(schema, diff);
          appliedDiffs.add(diff);
          autoCount++;
        } catch (e) {
          throw MigrationException(
            'Failed to auto-migrate table ${schema.tableName}',
            failedVersion: currentVersion,
            cause: e,
          );
        }
      }
    }

    // Run custom migration steps.
    final pendingSteps =
        config.migrations
            .where(
              (s) => s.version > currentVersion && s.version <= targetVersion,
            )
            .toList()
          ..sort((a, b) => a.version.compareTo(b.version));

    for (final step in pendingSteps) {
      try {
        db.execute('BEGIN');
        await step.up(db);
        db.execute('COMMIT');
        _recordMigration(step.version, step.description, '');
        customCount++;
      } catch (e) {
        try {
          db.execute('ROLLBACK');
        } catch (_) {}
        throw MigrationException(
          'Custom migration failed: ${step.description}',
          failedVersion: step.version,
          cause: e,
        );
      }
    }

    // Update version.
    _introspector.setUserVersion(targetVersion);

    if (currentVersion != targetVersion) {
      _recordMigration(
        targetVersion,
        'Migration to v$targetVersion',
        _computeChecksum(schemas),
      );
    }

    if (config.onAfterMigrate != null && currentVersion != targetVersion) {
      await config.onAfterMigrate!(currentVersion, targetVersion);
    }

    return MigrationResult(
      fromVersion: currentVersion,
      toVersion: targetVersion,
      autoMigrationsApplied: autoCount,
      customMigrationsApplied: customCount,
      appliedDiffs: appliedDiffs,
    );
  }

  /// Apply a single schema diff to the database.
  void _applySchemaDiff(ModelSchema<dynamic> schema, SchemaDiff diff) {
    if (diff.isNewTable) {
      _createTable(schema);
      return;
    }

    if (diff.requiresRebuild) {
      final actual = _introspector.introspectTable(schema.tableName)!;
      _rebuilder.rebuild(
        schema: schema,
        diff: diff,
        actualColumnNames: actual.columns.map((c) => c.name).toList(),
      );
    } else {
      // Non-destructive changes: ADD COLUMN and index changes.
      for (final colDiff in diff.columnDiffs) {
        if (colDiff.type == ColumnDiffType.added) {
          _addColumn(schema.tableName, colDiff.desired!);
        }
        // defaultChanged doesn't require rebuild — it only affects new rows
        // and SQLite doesn't support ALTER COLUMN to change defaults,
        // but we skip it here since it's non-structural.
      }
    }

    // Apply index changes.
    for (final idxDiff in diff.indexDiffs) {
      switch (idxDiff.type) {
        case IndexDiffType.added:
          _createIndex(schema.tableName, idxDiff.desired!);
          break;
        case IndexDiffType.removed:
          db.execute('DROP INDEX IF EXISTS ${idxDiff.indexName}');
          break;
        case IndexDiffType.modified:
          db.execute('DROP INDEX IF EXISTS ${idxDiff.indexName}');
          _createIndex(schema.tableName, idxDiff.desired!);
          break;
      }
    }
  }

  void _addColumn(String tableName, ColumnDefinition col) {
    final buf = StringBuffer('ALTER TABLE $tableName ADD COLUMN ')
      ..write(col.name)
      ..write(' ')
      ..write(col.sqliteType.sql);

    // SQLite requires nullable OR has default for ALTER TABLE ADD COLUMN.
    if (!col.nullable && col.defaultValue == null) {
      // Use type-appropriate zero value.
      final defaultVal = _zeroDefault(col.sqliteType);
      buf.write(' NOT NULL DEFAULT $defaultVal');
    } else {
      if (!col.nullable) {
        buf.write(' NOT NULL');
      }
      if (col.defaultValue != null) {
        buf.write(' DEFAULT ${_sqlLiteral(col.defaultValue)}');
      }
    }

    db.execute(buf.toString());
  }

  void _createIndex(String tableName, IndexDefinition idx) {
    final unique = idx.unique ? 'UNIQUE ' : '';
    final cols = idx.columns.join(', ');
    db.execute(
      'CREATE ${unique}INDEX IF NOT EXISTS ${idx.name} ON $tableName ($cols)',
    );
  }

  void _createTable(ModelSchema<dynamic> schema) {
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

    for (final meta in _metaColumnNames) {
      columnDefs.add('$meta INTEGER');
    }

    db.execute(
      'CREATE TABLE IF NOT EXISTS ${schema.tableName} '
      '(${columnDefs.join(', ')})',
    );

    for (final idx in schema.indexes) {
      _createIndex(schema.tableName, idx);
    }
  }

  void _ensureMigrationsTable() {
    db.execute(
      'CREATE TABLE IF NOT EXISTS _fd_migrations ('
      'version INTEGER NOT NULL, '
      'applied_at INTEGER NOT NULL, '
      'description TEXT NOT NULL, '
      'checksum TEXT NOT NULL'
      ')',
    );
  }

  void _recordMigration(int version, String description, String checksum) {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    db.execute(
      'INSERT INTO _fd_migrations (version, applied_at, description, checksum) '
      'VALUES (?, ?, ?, ?)',
      [version, now, description, checksum],
    );
  }

  /// Returns the migration history.
  List<MigrationRecord> getMigrationHistory() {
    _ensureMigrationsTable();
    final result = db.select(
      'SELECT * FROM _fd_migrations ORDER BY applied_at ASC',
    );
    return result.map((row) {
      return MigrationRecord(
        version: row['version'] as int,
        appliedAt: DateTime.fromMillisecondsSinceEpoch(
          row['applied_at'] as int,
          isUtc: true,
        ),
        description: row['description'] as String,
        checksum: row['checksum'] as String,
      );
    }).toList();
  }

  int _computeTargetVersion(int currentVersion, MigrationConfig config) {
    if (config.schemaVersion != null) return config.schemaVersion!;
    if (config.migrations.isNotEmpty) {
      final maxStep = config.migrations
          .map((s) => s.version)
          .reduce((a, b) => a > b ? a : b);
      return maxStep > currentVersion ? maxStep : currentVersion + 1;
    }
    return currentVersion + 1;
  }

  String _computeChecksum(List<ModelSchema<dynamic>> schemas) {
    final parts = <int>[];
    for (final schema in schemas) {
      parts.add(schema.tableName.hashCode);
      for (final col in schema.columns) {
        parts.add(
          Object.hash(col.name, col.sqliteType, col.nullable, col.isPrimaryKey),
        );
      }
      for (final idx in schema.indexes) {
        parts.add(
          Object.hash(idx.name, idx.unique, Object.hashAll(idx.columns)),
        );
      }
    }
    return Object.hashAll(parts).toString();
  }

  String _sqlLiteral(dynamic value) {
    if (value == null) return 'NULL';
    if (value is String) return "'${value.replaceAll("'", "''")}'";
    return value.toString();
  }

  String _zeroDefault(SqliteType type) {
    return switch (type) {
      SqliteType.text => "''",
      SqliteType.integer => '0',
      SqliteType.real => '0.0',
      SqliteType.blob => "X''",
    };
  }
}
