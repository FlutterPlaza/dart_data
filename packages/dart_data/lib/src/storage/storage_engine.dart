import 'dart:async';
import '../model/sync_model_base.dart';

/// Abstract storage engine interface.
/// Implementations provide the actual database operations.
abstract class StorageEngine {
  /// Initialize the storage engine (open database, create tables)
  Future<void> initialize();

  /// Register a model schema (creates/migrates table)
  Future<void> registerSchema(ModelSchema<dynamic> schema);

  /// Insert a new record. Returns the inserted data with any generated fields.
  Future<Map<String, dynamic>> insert(
    String tableName,
    Map<String, dynamic> data,
  );

  /// Update an existing record. Returns the updated data.
  Future<Map<String, dynamic>> update(
    String tableName,
    String id,
    Map<String, dynamic> data,
  );

  /// Delete a record by ID. If [hard] is false, sets deletedAt (soft delete).
  Future<void> delete(String tableName, String id, {bool hard = false});

  /// Find a single record by ID. Returns null if not found.
  Future<Map<String, dynamic>?> findById(
    String tableName,
    String id, {
    bool includeDeleted = false,
  });

  /// Find all records matching optional criteria.
  Future<List<Map<String, dynamic>>> findAll(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
    String? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  });

  /// Count records matching optional criteria.
  Future<int> count(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
  });

  /// Execute multiple operations in a single transaction.
  Future<T> transaction<T>(Future<T> Function() action);

  /// Watch a single record by ID. Emits the current value and on changes.
  Stream<Map<String, dynamic>?> watch(String tableName, String id);

  /// Watch all records matching criteria. Emits current values and on changes.
  Stream<List<Map<String, dynamic>>> watchAll(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
    String? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  });

  /// Clear all data from a table.
  Future<void> clearTable(String tableName);

  /// Clear all data from all tables.
  Future<void> clearAll();

  /// Close the storage engine and release resources.
  Future<void> close();

  /// Whether the storage engine has been initialized.
  bool get isInitialized;
}
