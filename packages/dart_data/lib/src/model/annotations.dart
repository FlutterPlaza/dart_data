import 'package:meta/meta.dart';

/// Conflict resolution strategies
enum ConflictStrategy {
  lastWriteWins,
  serverWins,
  clientWins,
  fieldLevelMerge,
  threeWayMerge,
  manual,
}

/// Sync policy options
enum SyncPolicy {
  auto, // Sync automatically on change + connectivity
  manual, // Only sync when explicitly triggered
  periodic, // Sync on a timer
}

/// Marks a class as a sync-enabled model
@immutable
class SyncModel {
  final String? tableName; // defaults to snake_case of class name
  final ConflictStrategy? conflictStrategy;
  final SyncPolicy syncPolicy;
  final Duration? syncInterval; // for periodic sync

  const SyncModel({
    this.tableName,
    this.conflictStrategy,
    this.syncPolicy = SyncPolicy.auto,
    this.syncInterval,
  });
}

/// Marks a field as sync-enabled (all non-ignored fields are synced by default)
@immutable
class SyncField {
  final bool index; // Create SQLite index
  final bool nullable; // Allow null values
  final String? columnName; // Custom column name
  final ConflictStrategy? conflictStrategy; // Per-field override
  final dynamic defaultValue; // Default value for new records

  const SyncField({
    this.index = false,
    this.nullable = false,
    this.columnName,
    this.conflictStrategy,
    this.defaultValue,
  });
}

/// Marks a field's primary key
@immutable
class SyncId {
  final bool autoGenerate; // Auto-generate UUID

  const SyncId({this.autoGenerate = true});
}

/// Marks a field as not synced (local-only)
@immutable
class SyncIgnore {
  const SyncIgnore();
}

/// Marks a field as indexed in the database
@immutable
class SyncIndex {
  final bool unique;
  final List<String>? composite; // For composite indexes

  const SyncIndex({this.unique = false, this.composite});
}
