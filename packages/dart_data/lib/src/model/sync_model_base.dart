import 'field_types.dart';

/// Base mixin for all sync-enabled models.
/// Generated code will implement the abstract members.
mixin SyncModelBase {
  /// The model's primary key
  String get id;

  /// Convert model to a JSON map
  Map<String, dynamic> toJson();

  /// The table name in the local database
  static String get tableName =>
      throw UnimplementedError('Must be implemented by generated code');

  /// Metadata for sync tracking
  DateTime? get createdAt;
  DateTime? get updatedAt;
  DateTime? get deletedAt; // For soft deletes
  DateTime? get lastSyncedAt;

  /// Whether this record has been soft-deleted
  bool get isDeleted => deletedAt != null;

  /// Whether this record has been synced at least once
  bool get isSynced => lastSyncedAt != null;

  /// Whether this record has local changes not yet synced
  bool get isDirty;
}

/// Schema information for a model type.
/// Generated code creates a concrete instance for each @SyncModel class.
abstract class ModelSchema<T> {
  /// The model type name
  String get modelName;

  /// The database table name
  String get tableName;

  /// Column definitions for the model
  List<ColumnDefinition> get columns;

  /// Index definitions
  List<IndexDefinition> get indexes;

  /// Create a model instance from a JSON map
  T fromJson(Map<String, dynamic> json);

  /// Convert a model instance to a JSON map
  Map<String, dynamic> toJson(T model);

  /// Get the primary key value from a model instance
  String getId(T model);
}

/// Defines a database column
class ColumnDefinition {
  final String name;
  final String dartName;
  final SqliteType sqliteType;
  final bool nullable;
  final bool isPrimaryKey;
  final bool isIndexed;
  final dynamic defaultValue;
  final String? foreignKeyTable; // For BelongsTo relationships
  final String? foreignKeyColumn;

  const ColumnDefinition({
    required this.name,
    required this.dartName,
    required this.sqliteType,
    this.nullable = false,
    this.isPrimaryKey = false,
    this.isIndexed = false,
    this.defaultValue,
    this.foreignKeyTable,
    this.foreignKeyColumn,
  });
}

/// Defines a database index
class IndexDefinition {
  final String name;
  final List<String> columns;
  final bool unique;

  const IndexDefinition({
    required this.name,
    required this.columns,
    this.unique = false,
  });
}
