import 'dart:async';

import 'package:uuid/uuid.dart';

import '../util/deep_equals.dart' as util;
import 'clock.dart';
import 'sync_operation.dart';

/// Tracks local mutations and creates [SyncOperation] records.
///
/// The [ChangeTracker] intercepts all local mutations (create, update, delete)
/// and produces corresponding [SyncOperation] records that the sync engine
/// will process. It provides:
///
/// - **No-op detection**: Updates that do not change any field are silently
///   skipped (returns `null`).
/// - **Coalescing**: Multiple mutations to the same record are merged into a
///   single operation when possible (e.g. create + update = updated create,
///   create + delete = no-op, update + update = merged update).
/// - **Transactions**: Operations can be grouped via [beginTransaction] /
///   [endTransaction] and rolled back atomically with [rollbackTransaction].
/// - **HLC ordering**: Every operation receives a monotonically-increasing
///   [HybridLogicalClock] timestamp for causal ordering across devices.
/// - **Operation stream**: New operations are broadcast on [onOperation] so
///   that the sync engine can react immediately.
///
/// Operations are stored in an in-memory list. Persistence across app restarts
/// will be added in a later phase when the storage layer integration deepens.
class ChangeTracker {
  final String _nodeId;
  HybridLogicalClock _clock;
  int _sequenceCounter = 0;
  String? _currentTransactionId;
  bool _trackingEnabled = true;
  static const _uuid = Uuid();

  /// In-memory backing store for operations.
  final List<SyncOperation> _operations = [];

  /// Stream of new operations as they are created.
  final _operationController = StreamController<SyncOperation>.broadcast();

  /// A broadcast stream that emits each [SyncOperation] as it is created.
  Stream<SyncOperation> get onOperation => _operationController.stream;

  /// Creates a [ChangeTracker].
  ///
  /// [nodeId] uniquely identifies this device/node in the distributed system.
  /// An optional [initialClock] can be supplied (e.g. restored from storage);
  /// otherwise a fresh HLC seeded from [DateTime.now] is used.
  ChangeTracker({required String nodeId, HybridLogicalClock? initialClock})
    : _nodeId = nodeId,
      _clock = initialClock ?? HybridLogicalClock.now(nodeId);

  // ---------------------------------------------------------------------------
  // Public API
  // ---------------------------------------------------------------------------

  /// The current [HybridLogicalClock] value.
  HybridLogicalClock get clock => _clock;

  /// The unique node identifier for this tracker.
  String get nodeId => _nodeId;

  /// Whether change tracking is currently enabled.
  bool get isTrackingEnabled => _trackingEnabled;

  /// Initialize the change tracker.
  ///
  /// Currently a no-op since we use in-memory storage. In a future phase this
  /// will create or open the persistent `_sync_operations` table.
  Future<void> initialize() async {
    // No-op for in-memory implementation.
    // Future: create _sync_operations table in StorageEngine.
  }

  /// Track a **create** operation.
  ///
  /// Returns the created [SyncOperation]. If tracking is disabled the
  /// operation is still returned (for caller convenience) but is **not**
  /// persisted to the internal list or emitted on the stream.
  Future<SyncOperation> trackCreate({
    required String modelType,
    required String recordId,
    required Map<String, dynamic> payload,
  }) async {
    _clock = _clock.increment();

    final op = SyncOperation(
      id: _uuid.v4(),
      modelType: modelType,
      recordId: recordId,
      type: OperationType.create,
      payload: Map<String, dynamic>.from(payload),
      changedFields: payload.keys.toSet(),
      hlc: _clock,
      sequenceNumber: ++_sequenceCounter,
      transactionId: _currentTransactionId,
    );

    if (!_trackingEnabled) return op;

    _persistOperation(op);
    _operationController.add(op);
    return op;
  }

  /// Track an **update** operation.
  ///
  /// [previousData] is compared against [newData] to compute the diff.
  ///
  /// Returns `null` when:
  /// - No fields actually changed (no-op detection).
  ///
  /// Returns a (possibly coalesced) [SyncOperation] otherwise.
  Future<SyncOperation?> trackUpdate({
    required String modelType,
    required String recordId,
    required Map<String, dynamic> newData,
    required Map<String, dynamic> previousData,
  }) async {
    // Compute changed fields, skipping metadata fields (prefixed with '_').
    final changedFields = <String>{};
    for (final key in newData.keys) {
      if (key.startsWith('_')) continue;
      if (!_deepEquals(newData[key], previousData[key])) {
        changedFields.add(key);
      }
    }

    // No-op detection: nothing changed.
    if (changedFields.isEmpty) return null;

    // ------------------------------------------------------------------
    // Coalescing: merge into a pending create if one exists.
    // ------------------------------------------------------------------
    final pendingCreate = _findPendingOperation(
      modelType,
      recordId,
      OperationType.create,
    );
    if (pendingCreate != null) {
      final updatedPayload = Map<String, dynamic>.from(pendingCreate.payload);
      for (final field in changedFields) {
        updatedPayload[field] = newData[field];
      }
      final updated = pendingCreate.copyWith(
        payload: updatedPayload,
        changedFields: {...pendingCreate.changedFields, ...changedFields},
      );
      _updateOperation(updated);
      if (_trackingEnabled) {
        _operationController.add(updated);
      }
      return updated;
    }

    // ------------------------------------------------------------------
    // Coalescing: merge into a pending update if one exists.
    // ------------------------------------------------------------------
    final pendingUpdate = _findPendingOperation(
      modelType,
      recordId,
      OperationType.update,
    );
    if (pendingUpdate != null) {
      final updatedPayload = Map<String, dynamic>.from(pendingUpdate.payload);
      for (final field in changedFields) {
        updatedPayload[field] = newData[field];
      }
      final updated = pendingUpdate.copyWith(
        payload: updatedPayload,
        changedFields: {...pendingUpdate.changedFields, ...changedFields},
      );
      _updateOperation(updated);
      if (_trackingEnabled) {
        _operationController.add(updated);
      }
      return updated;
    }

    // ------------------------------------------------------------------
    // New update operation.
    // ------------------------------------------------------------------
    _clock = _clock.increment();

    final op = SyncOperation(
      id: _uuid.v4(),
      modelType: modelType,
      recordId: recordId,
      type: OperationType.update,
      payload: {for (final f in changedFields) f: newData[f]},
      changedFields: changedFields,
      hlc: _clock,
      sequenceNumber: ++_sequenceCounter,
      transactionId: _currentTransactionId,
    );

    if (!_trackingEnabled) return op;

    _persistOperation(op);
    _operationController.add(op);
    return op;
  }

  /// Track a **delete** operation.
  ///
  /// Returns `null` when the record has a pending **create** that was never
  /// synced (the create and delete cancel out).
  ///
  /// [hard] indicates whether this is a hard delete (permanent removal) or a
  /// soft delete (sets `deletedAt`).
  Future<SyncOperation?> trackDelete({
    required String modelType,
    required String recordId,
    bool hard = false,
  }) async {
    // ------------------------------------------------------------------
    // Coalescing: if the record was created locally and never synced, the
    // create + delete is a no-op.
    // ------------------------------------------------------------------
    final pendingCreate = _findPendingOperation(
      modelType,
      recordId,
      OperationType.create,
    );
    if (pendingCreate != null) {
      _removeOperation(pendingCreate.id);
      // Also remove any pending updates for this record.
      final pendingUpdate = _findPendingOperation(
        modelType,
        recordId,
        OperationType.update,
      );
      if (pendingUpdate != null) {
        _removeOperation(pendingUpdate.id);
      }
      return null; // No-op: record was never synced.
    }

    // ------------------------------------------------------------------
    // Coalescing: remove any pending update; a delete supersedes it.
    // ------------------------------------------------------------------
    final pendingUpdate = _findPendingOperation(
      modelType,
      recordId,
      OperationType.update,
    );
    if (pendingUpdate != null) {
      _removeOperation(pendingUpdate.id);
    }

    _clock = _clock.increment();

    final op = SyncOperation(
      id: _uuid.v4(),
      modelType: modelType,
      recordId: recordId,
      type: OperationType.delete,
      payload: {'hard': hard},
      changedFields: <String>{},
      hlc: _clock,
      sequenceNumber: ++_sequenceCounter,
      transactionId: _currentTransactionId,
    );

    if (!_trackingEnabled) return op;

    _persistOperation(op);
    _operationController.add(op);
    return op;
  }

  // ---------------------------------------------------------------------------
  // Transactions
  // ---------------------------------------------------------------------------

  /// Begin a transaction group.
  ///
  /// All operations tracked until [endTransaction] is called will share the
  /// returned transaction ID.
  String beginTransaction() {
    _currentTransactionId = _uuid.v4();
    return _currentTransactionId!;
  }

  /// End the current transaction group.
  ///
  /// Subsequent operations will not carry a transaction ID until
  /// [beginTransaction] is called again.
  void endTransaction() {
    _currentTransactionId = null;
  }

  /// Rollback: remove **all** operations with the given [transactionId].
  Future<void> rollbackTransaction(String transactionId) async {
    _operations.removeWhere((op) => op.transactionId == transactionId);
  }

  // ---------------------------------------------------------------------------
  // Querying
  // ---------------------------------------------------------------------------

  /// Returns all operations with [SyncOpStatus.pending].
  ///
  /// The list is ordered by [SyncOperation.sequenceNumber] (ascending).
  Future<List<SyncOperation>> getPendingOperations() async {
    final pending =
        _operations.where((op) => op.status == SyncOpStatus.pending).toList()
          ..sort((a, b) => a.sequenceNumber.compareTo(b.sequenceNumber));
    return pending;
  }

  /// Returns the number of pending operations.
  Future<int> getPendingCount() async {
    return _operations.where((op) => op.status == SyncOpStatus.pending).length;
  }

  /// Returns all operations currently stored (regardless of status).
  List<SyncOperation> get allOperations => List.unmodifiable(_operations);

  // ---------------------------------------------------------------------------
  // Enable / Disable
  // ---------------------------------------------------------------------------

  /// Enable or disable change tracking.
  ///
  /// When disabled, [trackCreate], [trackUpdate], and [trackDelete] still
  /// return [SyncOperation] instances (so callers can inspect them) but the
  /// operations are **not** persisted to the internal list and are **not**
  /// emitted on [onOperation].
  ///
  /// This is useful during sync pulls to avoid re-tracking remote changes as
  /// local mutations.
  void setTrackingEnabled(bool enabled) {
    _trackingEnabled = enabled;
  }

  // ---------------------------------------------------------------------------
  // Clock management
  // ---------------------------------------------------------------------------

  /// Merge the local clock with a [remote] HLC.
  ///
  /// Call this when receiving remote changes so that the local clock stays
  /// ahead of all observed timestamps.
  void mergeRemoteClock(HybridLogicalClock remote) {
    _clock = _clock.merge(remote);
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  /// Release resources held by this tracker.
  ///
  /// After calling [dispose] the [onOperation] stream is closed and no further
  /// operations should be tracked.
  void dispose() {
    _operationController.close();
  }

  // ---------------------------------------------------------------------------
  // Private helpers
  // ---------------------------------------------------------------------------

  /// Find a pending operation matching the given criteria.
  SyncOperation? _findPendingOperation(
    String modelType,
    String recordId,
    OperationType type,
  ) {
    for (final op in _operations) {
      if (op.modelType == modelType &&
          op.recordId == recordId &&
          op.type == type &&
          op.status == SyncOpStatus.pending) {
        return op;
      }
    }
    return null;
  }

  /// Add an operation to the in-memory list.
  void _persistOperation(SyncOperation op) {
    _operations.add(op);
  }

  /// Replace an existing operation (by id) with an updated version.
  void _updateOperation(SyncOperation updated) {
    final index = _operations.indexWhere((op) => op.id == updated.id);
    if (index != -1) {
      _operations[index] = updated;
    }
  }

  /// Remove an operation by id.
  void _removeOperation(String id) {
    _operations.removeWhere((op) => op.id == id);
  }

  /// Deep-equality check for payload values.
  ///
  /// Delegates to the shared [util.deepEquals] utility.
  bool _deepEquals(dynamic a, dynamic b) => util.deepEquals(a, b);
}
