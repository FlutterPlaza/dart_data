import 'dart:async';
import 'package:sqlite3/sqlite3.dart';
import '../model/sync_model_base.dart';
import 'encryption_config.dart';
import 'encryption_pragma.dart';
import 'storage_engine.dart';

/// Metadata columns automatically added to every model table.
const _metaColumns = [
  '_created_at',
  '_updated_at',
  '_deleted_at',
  '_last_synced_at',
];

/// SQLite-based implementation of [StorageEngine].
///
/// Uses the `sqlite3` package for synchronous database access, wrapped in
/// [Future]s to satisfy the async [StorageEngine] interface.
///
/// Pass `':memory:'` as [path] for an in-memory database (useful for testing).
class SqliteStorage implements StorageEngine {
  /// File system path or `':memory:'` for an in-memory database.
  final String path;

  Database? _db;
  bool _initialized = false;
  bool _inTransaction = false;

  /// Registered schemas keyed by table name.
  final Map<String, ModelSchema<dynamic>> _schemas = {};

  /// Active watchers keyed by table name.
  final Map<String, List<_TableWatcher>> _watchers = {};

  /// Optional encryption configuration.
  final EncryptionConfig? encryptionConfig;

  /// Pragma runner for encryption operations (injectable for testing).
  final EncryptionPragmaRunner _pragmaRunner;

  SqliteStorage({
    this.path = ':memory:',
    this.encryptionConfig,
    EncryptionPragmaRunner? pragmaRunner,
  }) : _pragmaRunner = pragmaRunner ?? EncryptionPragmaRunner();

  /// Provides direct access to the underlying [Database].
  /// Throws [StateError] if the storage has not been initialized.
  Database get db {
    if (_db == null) throw StateError('Storage not initialized');
    return _db!;
  }

  @override
  bool get isInitialized => _initialized;

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  /// Whether the database is configured with encryption.
  bool get isEncrypted => encryptionConfig != null;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    _db = sqlite3.open(path);

    // Apply encryption BEFORE any other PRAGMAs.
    if (encryptionConfig != null) {
      _pragmaRunner.applyEncryption(db, encryptionConfig!);
    }

    // Enable WAL mode for better concurrent read performance.
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('PRAGMA foreign_keys=ON');
    _initialized = true;
  }

  /// Rotate the encryption key.
  ///
  /// Requires the storage to be initialized and configured with encryption.
  /// Throws [StateError] if not initialized or not encrypted.
  /// Throws [KeyRotationException] if rotation fails.
  Future<void> rotateKey(EncryptionConfig newConfig) async {
    _ensureInitialized();
    if (encryptionConfig == null) {
      throw StateError('Cannot rotate key: storage is not encrypted');
    }
    _pragmaRunner.rotateKey(db, newConfig);
  }

  @override
  Future<void> close() async {
    _ensureInitialized();
    // Close all watchers.
    for (final watchers in _watchers.values) {
      for (final w in watchers) {
        await w.controller.close();
      }
    }
    _watchers.clear();
    db.dispose();
    _db = null;
    _initialized = false;
  }

  // ---------------------------------------------------------------------------
  // Schema
  // ---------------------------------------------------------------------------

  @override
  Future<void> registerSchema(ModelSchema<dynamic> schema) async {
    _ensureInitialized();

    _schemas[schema.tableName] = schema;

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

    // Add metadata columns (all nullable INTEGER for epoch milliseconds).
    for (final meta in _metaColumns) {
      columnDefs.add('$meta INTEGER');
    }

    final createTable =
        'CREATE TABLE IF NOT EXISTS ${schema.tableName} '
        '(${columnDefs.join(', ')})';
    db.execute(createTable);

    // Create indexes.
    for (final idx in schema.indexes) {
      final unique = idx.unique ? 'UNIQUE ' : '';
      final cols = idx.columns.join(', ');
      db.execute(
        'CREATE ${unique}INDEX IF NOT EXISTS ${idx.name} '
        'ON ${schema.tableName} ($cols)',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // CRUD
  // ---------------------------------------------------------------------------

  @override
  Future<Map<String, dynamic>> insert(
    String tableName,
    Map<String, dynamic> data,
  ) async {
    _ensureInitialized();

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final row = Map<String, dynamic>.from(data);
    row['_created_at'] = now;
    row['_updated_at'] = now;

    final columns = row.keys.toList();
    final placeholders = List.filled(columns.length, '?').join(', ');
    final values = columns.map((c) => row[c]).toList();

    final sql =
        'INSERT INTO $tableName (${columns.join(', ')}) '
        'VALUES ($placeholders)';
    db.execute(sql, values);

    _notifyWatchers(tableName);
    return row;
  }

  @override
  Future<Map<String, dynamic>> update(
    String tableName,
    String id,
    Map<String, dynamic> data,
  ) async {
    _ensureInitialized();

    // Look up the primary key column.
    final pkColumn = _primaryKeyColumn(tableName);

    // Check that the record exists.
    final existing = await findById(tableName, id, includeDeleted: true);
    if (existing == null) {
      throw StateError('Record with $pkColumn=$id not found in $tableName');
    }

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final row = Map<String, dynamic>.from(data);
    row['_updated_at'] = now;
    // Never overwrite _created_at via update.
    row.remove('_created_at');

    final setClauses = <String>[];
    final values = <dynamic>[];
    for (final entry in row.entries) {
      setClauses.add('${entry.key} = ?');
      values.add(entry.value);
    }
    values.add(id);

    final sql =
        'UPDATE $tableName SET ${setClauses.join(', ')} WHERE $pkColumn = ?';
    db.execute(sql, values);

    _notifyWatchers(tableName);

    // Return the full merged row.
    return (await findById(tableName, id, includeDeleted: true))!;
  }

  @override
  Future<void> delete(String tableName, String id, {bool hard = false}) async {
    _ensureInitialized();
    final pkColumn = _primaryKeyColumn(tableName);

    if (hard) {
      db.execute('DELETE FROM $tableName WHERE $pkColumn = ?', [id]);
    } else {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      db.execute(
        'UPDATE $tableName SET _deleted_at = ?, _updated_at = ? '
        'WHERE $pkColumn = ?',
        [now, now, id],
      );
    }

    _notifyWatchers(tableName);
  }

  // ---------------------------------------------------------------------------
  // Query
  // ---------------------------------------------------------------------------

  @override
  Future<Map<String, dynamic>?> findById(
    String tableName,
    String id, {
    bool includeDeleted = false,
  }) async {
    _ensureInitialized();
    final pkColumn = _primaryKeyColumn(tableName);

    final whereParts = <String>['$pkColumn = ?'];
    final args = <dynamic>[id];

    if (!includeDeleted) {
      whereParts.add('_deleted_at IS NULL');
    }

    final sql =
        'SELECT * FROM $tableName WHERE ${whereParts.join(' AND ')} LIMIT 1';
    final result = db.select(sql, args);
    if (result.isEmpty) return null;
    return _rowToMap(result.first);
  }

  @override
  Future<List<Map<String, dynamic>>> findAll(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
    String? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  }) async {
    _ensureInitialized();

    final sql = _buildSelectSql(
      tableName,
      where: where,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
      includeDeleted: includeDeleted,
    );
    final args = whereArgs ?? [];

    final result = db.select(sql, args);
    return result.map(_rowToMap).toList();
  }

  @override
  Future<int> count(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
  }) async {
    _ensureInitialized();

    final whereParts = <String>[];
    if (where != null) {
      whereParts.add(where);
    }

    final sql = StringBuffer('SELECT COUNT(*) AS c FROM $tableName');
    if (whereParts.isNotEmpty) {
      sql.write(' WHERE ${whereParts.join(' AND ')}');
    }

    final result = db.select(sql.toString(), whereArgs ?? []);
    return result.first['c'] as int;
  }

  // ---------------------------------------------------------------------------
  // Transaction
  // ---------------------------------------------------------------------------

  @override
  Future<T> transaction<T>(Future<T> Function() action) async {
    _ensureInitialized();

    if (_inTransaction) {
      // Already inside a transaction -- just run the action (nested).
      return action();
    }

    _inTransaction = true;
    db.execute('BEGIN');
    try {
      final result = await action();
      db.execute('COMMIT');
      return result;
    } catch (e) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      _inTransaction = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Watch
  // ---------------------------------------------------------------------------

  @override
  Stream<Map<String, dynamic>?> watch(String tableName, String id) {
    _ensureInitialized();

    late _TableWatcher watcher;
    // ignore: close_sinks
    final controller = StreamController<Map<String, dynamic>?>(
      onCancel: () {
        _watchers[tableName]?.remove(watcher);
      },
    );

    watcher = _TableWatcher(
      controller: controller,
      tableName: tableName,
      id: id,
      includeDeleted: false,
    );
    _watchers.putIfAbsent(tableName, () => []).add(watcher);

    // Emit the current value asynchronously.
    Future.microtask(() async {
      if (!controller.isClosed) {
        final current = await findById(tableName, id);
        if (!controller.isClosed) {
          controller.add(current);
        }
      }
    });

    return controller.stream;
  }

  @override
  Stream<List<Map<String, dynamic>>> watchAll(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
    String? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  }) {
    _ensureInitialized();

    late _TableWatcher watcher;
    // ignore: close_sinks
    final controller = StreamController<List<Map<String, dynamic>>>(
      onCancel: () {
        _watchers[tableName]?.remove(watcher);
      },
    );

    watcher = _TableWatcher(
      controller: controller,
      tableName: tableName,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
      includeDeleted: includeDeleted,
    );
    _watchers.putIfAbsent(tableName, () => []).add(watcher);

    // Emit the current value asynchronously.
    Future.microtask(() async {
      if (!controller.isClosed) {
        final current = await findAll(
          tableName,
          where: where,
          whereArgs: whereArgs,
          orderBy: orderBy,
          limit: limit,
          offset: offset,
          includeDeleted: includeDeleted,
        );
        if (!controller.isClosed) {
          controller.add(current);
        }
      }
    });

    return controller.stream;
  }

  // ---------------------------------------------------------------------------
  // Bulk / lifecycle
  // ---------------------------------------------------------------------------

  @override
  Future<void> clearTable(String tableName) async {
    _ensureInitialized();
    db.execute('DELETE FROM $tableName');
    _notifyWatchers(tableName);
  }

  @override
  Future<void> clearAll() async {
    _ensureInitialized();
    for (final tableName in _schemas.keys) {
      db.execute('DELETE FROM $tableName');
      _notifyWatchers(tableName);
    }
  }

  // ---------------------------------------------------------------------------
  // Private helpers
  // ---------------------------------------------------------------------------

  void _ensureInitialized() {
    if (!_initialized) {
      throw StateError('Storage not initialized. Call initialize() first.');
    }
  }

  /// Returns the primary key column name for [tableName].
  String _primaryKeyColumn(String tableName) {
    final schema = _schemas[tableName];
    if (schema == null) {
      // Fallback -- assume 'id'.
      return 'id';
    }
    for (final col in schema.columns) {
      if (col.isPrimaryKey) return col.name;
    }
    return 'id';
  }

  /// Builds a SELECT SQL string (without parameter values).
  String _buildSelectSql(
    String tableName, {
    String? where,
    String? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  }) {
    final sql = StringBuffer('SELECT * FROM $tableName');

    final whereParts = <String>[];
    if (!includeDeleted) {
      whereParts.add('_deleted_at IS NULL');
    }
    if (where != null) {
      whereParts.add(where);
    }
    if (whereParts.isNotEmpty) {
      sql.write(' WHERE ${whereParts.join(' AND ')}');
    }
    if (orderBy != null) {
      sql.write(' ORDER BY $orderBy');
    }
    if (limit != null) {
      sql.write(' LIMIT $limit');
    }
    if (offset != null) {
      sql.write(' OFFSET $offset');
    }

    return sql.toString();
  }

  /// Converts a sqlite3 [Row] to a plain [Map].
  Map<String, dynamic> _rowToMap(Row row) {
    final map = <String, dynamic>{};
    for (final key in row.keys) {
      map[key] = row[key];
    }
    return map;
  }

  /// Converts a Dart literal to a SQL literal string for DEFAULT values.
  String _sqlLiteral(dynamic value) {
    if (value == null) return 'NULL';
    if (value is String) return "'${value.replaceAll("'", "''")}'";
    return value.toString();
  }

  /// Notifies all active watchers for [tableName] by re-executing their query.
  void _notifyWatchers(String tableName) {
    final watchers = _watchers[tableName];
    if (watchers == null || watchers.isEmpty) return;

    // Schedule notifications as microtasks so that the caller's mutation
    // completes before listeners fire.
    Future.microtask(() async {
      for (final w in List.of(watchers)) {
        if (w.controller.isClosed) continue;

        if (w.id != null) {
          // Single-record watcher.
          final result = await findById(tableName, w.id!);
          if (!w.controller.isClosed) {
            (w.controller as StreamController<Map<String, dynamic>?>).add(
              result,
            );
          }
        } else {
          // All-records watcher.
          final result = await findAll(
            tableName,
            where: w.where,
            whereArgs: w.whereArgs,
            orderBy: w.orderBy,
            limit: w.limit,
            offset: w.offset,
            includeDeleted: w.includeDeleted,
          );
          if (!w.controller.isClosed) {
            (w.controller as StreamController<List<Map<String, dynamic>>>).add(
              result,
            );
          }
        }
      }
    });
  }
}

/// Internal descriptor for an active watcher subscription.
class _TableWatcher {
  final StreamController<dynamic> controller;
  final String tableName;
  final String? id;
  final String? where;
  final List<dynamic>? whereArgs;
  final String? orderBy;
  final int? limit;
  final int? offset;
  final bool includeDeleted;

  _TableWatcher({
    required this.controller,
    required this.tableName,
    this.id,
    this.where,
    this.whereArgs,
    this.orderBy,
    this.limit,
    this.offset,
    this.includeDeleted = false,
  });
}
