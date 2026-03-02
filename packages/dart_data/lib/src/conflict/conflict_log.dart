import '../model/annotations.dart';
import 'conflict_resolver.dart';

/// An immutable record of a conflict resolution event.
class ConflictRecord {
  /// Unique identifier for this record.
  final String id;

  /// The model type involved (e.g. 'Todo').
  final String modelType;

  /// The record ID that was in conflict.
  final String recordId;

  /// The strategy that was used to resolve the conflict.
  final ConflictStrategy strategy;

  /// The outcome of the resolution.
  final ConflictOutcome outcome;

  /// The local (client) data at the time of conflict.
  final Map<String, dynamic> localData;

  /// The server data at the time of conflict.
  final Map<String, dynamic> serverData;

  /// The resolved data (null if unresolved).
  final Map<String, dynamic>? resolvedData;

  /// Human-readable description of the resolution.
  final String? description;

  /// When the conflict was detected/resolved.
  final DateTime timestamp;

  const ConflictRecord({
    required this.id,
    required this.modelType,
    required this.recordId,
    required this.strategy,
    required this.outcome,
    required this.localData,
    required this.serverData,
    this.resolvedData,
    this.description,
    required this.timestamp,
  });

  @override
  String toString() =>
      'ConflictRecord(id: $id, model: $modelType, record: $recordId, '
      'strategy: $strategy, outcome: $outcome)';
}

/// In-memory audit log for conflict resolution events.
///
/// Stores [ConflictRecord]s for inspection and debugging. The log is
/// bounded by [maxSize] — when full, the oldest entries are evicted.
class ConflictLog {
  final int maxSize;
  final List<ConflictRecord> _records = [];

  ConflictLog({this.maxSize = 1000});

  /// Add a record to the log.
  ///
  /// If the log is at capacity, the oldest record is removed first.
  void add(ConflictRecord record) {
    if (_records.length >= maxSize) {
      _records.removeAt(0);
    }
    _records.add(record);
  }

  /// All records in chronological order (oldest first).
  List<ConflictRecord> get records => List.unmodifiable(_records);

  /// Number of records in the log.
  int get length => _records.length;

  /// Whether the log is empty.
  bool get isEmpty => _records.isEmpty;

  /// Get records for a specific model type.
  List<ConflictRecord> forModelType(String modelType) {
    return _records.where((r) => r.modelType == modelType).toList();
  }

  /// Get records for a specific record ID.
  List<ConflictRecord> forRecord(String recordId) {
    return _records.where((r) => r.recordId == recordId).toList();
  }

  /// Get records with a specific outcome.
  List<ConflictRecord> withOutcome(ConflictOutcome outcome) {
    return _records.where((r) => r.outcome == outcome).toList();
  }

  /// Clear all records.
  void clear() {
    _records.clear();
  }
}
