import 'dart:async';

import 'package:uuid/uuid.dart';

import '../model/sync_model_base.dart';
import '../storage/storage_engine.dart';
import 'batch.dart';
import 'query.dart';

export 'batch.dart';
export 'query.dart';
export 'watcher.dart';

/// The main interface for CRUD operations on a model type.
///
/// Repository is generic over the model type [T] and requires a
/// [ModelSchema<T>] to handle serialization/deserialization and a
/// [StorageEngine] for persistence.
///
/// Usage:
/// ```dart
/// final repo = Repository<Todo>(schema: todoSchema, storage: engine);
///
/// // Create / update
/// final saved = await repo.save(todo);
///
/// // Read
/// final found = await repo.findById('some-id');
/// final all = await repo.findAll(
///   where: QueryBuilder().where('completed', equals: 0),
///   orderBy: OrderBy('created_at', descending: true),
///   limit: 20,
/// );
///
/// // Delete (soft by default)
/// await repo.delete(todo);
///
/// // Watch
/// repo.watch('some-id').listen((todo) => print(todo));
/// ```
class Repository<T> {
  final ModelSchema<T> schema;
  final StorageEngine storage;
  static const _uuid = Uuid();

  Repository({required this.schema, required this.storage});

  /// Save (insert or update) a record.
  ///
  /// If the record has an empty ID, a UUID v4 is auto-generated.
  /// If a record with the same ID already exists (including soft-deleted),
  /// it is updated; otherwise a new record is inserted.
  ///
  /// Returns the saved record deserialized from the storage result.
  Future<T> save(T model) async {
    final json = schema.toJson(model);
    final id = schema.getId(model);

    // Auto-generate ID if empty
    if (id.isEmpty) {
      json['id'] = _uuid.v4();
    }

    final existing = await storage.findById(
      schema.tableName,
      json['id'] as String,
      includeDeleted: true,
    );

    Map<String, dynamic> result;
    if (existing == null) {
      result = await storage.insert(schema.tableName, json);
    } else {
      result = await storage.update(
        schema.tableName,
        json['id'] as String,
        json,
      );
    }

    return schema.fromJson(result);
  }

  /// Find a record by its ID.
  ///
  /// Returns `null` if no record with the given [id] exists.
  /// Soft-deleted records are excluded by default; pass
  /// [includeDeleted] `true` to include them.
  Future<T?> findById(String id, {bool includeDeleted = false}) async {
    final data = await storage.findById(
      schema.tableName,
      id,
      includeDeleted: includeDeleted,
    );
    if (data == null) return null;
    return schema.fromJson(data);
  }

  /// Find all records matching optional query criteria.
  ///
  /// All parameters are optional:
  /// - [where] filters records using a [QueryBuilder].
  /// - [orderBy] orders results using an [OrderBy] builder.
  /// - [limit] and [offset] control pagination.
  /// - [includeDeleted] includes soft-deleted records when `true`.
  Future<List<T>> findAll({
    QueryBuilder? where,
    OrderBy? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  }) async {
    final results = await storage.findAll(
      schema.tableName,
      where: where?.toSql(),
      whereArgs: where?.args,
      orderBy: orderBy?.toSql(),
      limit: limit,
      offset: offset,
      includeDeleted: includeDeleted,
    );
    return results.map((data) => schema.fromJson(data)).toList();
  }

  /// Delete a record. Soft-deletes by default.
  ///
  /// Pass [hard] `true` to permanently remove the record.
  Future<void> delete(T model, {bool hard = false}) async {
    final id = schema.getId(model);
    await storage.delete(schema.tableName, id, hard: hard);
  }

  /// Delete a record by its [id].
  ///
  /// Pass [hard] `true` to permanently remove the record.
  Future<void> deleteById(String id, {bool hard = false}) async {
    await storage.delete(schema.tableName, id, hard: hard);
  }

  /// Execute multiple operations atomically within a transaction.
  ///
  /// If any operation throws, all changes are rolled back.
  Future<void> batch(
    Future<void> Function(BatchContext<T> batch) action,
  ) async {
    await storage.transaction(() async {
      final batchCtx = BatchContext<T>(this);
      await action(batchCtx);
    });
  }

  /// Watch a single record by [id].
  ///
  /// Emits the current value immediately, then emits again whenever
  /// the record is created, updated, or deleted.
  Stream<T?> watch(String id) {
    return storage.watch(schema.tableName, id).map((data) {
      if (data == null) return null;
      return schema.fromJson(data);
    });
  }

  /// Watch all records matching optional criteria.
  ///
  /// Emits the current matching set immediately, then re-emits
  /// whenever any matching record changes.
  Stream<List<T>> watchAll({
    QueryBuilder? where,
    OrderBy? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  }) {
    return storage
        .watchAll(
          schema.tableName,
          where: where?.toSql(),
          whereArgs: where?.args,
          orderBy: orderBy?.toSql(),
          limit: limit,
          offset: offset,
          includeDeleted: includeDeleted,
        )
        .map(
          (results) => results.map((data) => schema.fromJson(data)).toList(),
        );
  }

  /// Count records matching optional criteria.
  Future<int> count({QueryBuilder? where}) async {
    return storage.count(
      schema.tableName,
      where: where?.toSql(),
      whereArgs: where?.args,
    );
  }
}
