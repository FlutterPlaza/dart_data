import '../backend/sync_protocol.dart';
import 'sync_operation.dart';

/// Persistent FIFO queue for [SyncOperation]s with retry logic.
///
/// Operations are stored in-memory and processed in FIFO order.
/// Failed operations are retried with exponential backoff (configured via
/// [SyncProtocol]). Operations exceeding the maximum retry count are moved
/// to the dead-letter pool and can be inspected via [deadLetter].
///
/// Priority ordering: for the **same** record, deletes are dequeued before
/// updates, which are dequeued before creates. Operations targeting different
/// records are ordered by [SyncOperation.sequenceNumber] (FIFO).
class OperationQueue {
  final SyncProtocol _protocol;
  final List<SyncOperation> _queue = [];

  /// The maximum number of operations the queue will accept.
  int maxQueueSize;

  OperationQueue({SyncProtocol? protocol, this.maxQueueSize = 10000})
    : _protocol = protocol ?? const SyncProtocol();

  // ---------------------------------------------------------------------------
  // Enqueue
  // ---------------------------------------------------------------------------

  /// Add an operation to the queue.
  ///
  /// Returns `false` if the queue is at capacity.
  /// If an identical pending operation already exists (same model, record, and
  /// type), the call is treated as a no-op and returns `true`.
  bool enqueue(SyncOperation operation) {
    if (_queue.length >= maxQueueSize) return false;

    // Dedup: skip if an identical pending operation already exists.
    final existing = _queue
        .where(
          (op) =>
              op.modelType == operation.modelType &&
              op.recordId == operation.recordId &&
              op.type == operation.type &&
              op.status == SyncOpStatus.pending,
        )
        .firstOrNull;
    if (existing != null) return true; // Already queued

    _queue.add(operation);
    return true;
  }

  /// Add multiple operations to the queue.
  void enqueueAll(List<SyncOperation> operations) {
    for (final op in operations) {
      enqueue(op);
    }
  }

  // ---------------------------------------------------------------------------
  // Dequeue
  // ---------------------------------------------------------------------------

  /// Dequeue the next batch of pending operations (oldest first).
  ///
  /// Marks them as in-flight. Does **not** return operations that are already
  /// in-flight or that are waiting for retry backoff (i.e. [nextRetryAt] is in
  /// the future).
  ///
  /// Priority within a batch: for the same record, deletes come before updates,
  /// which come before creates. Operations for different records are ordered by
  /// [SyncOperation.sequenceNumber].
  List<SyncOperation> dequeue({int? batchSize}) {
    final limit = batchSize ?? _protocol.maxBatchSize;
    final now = DateTime.now().toUtc();

    // Get pending operations that are ready (not waiting for retry backoff).
    final ready = _queue
        .where(
          (op) =>
              op.status == SyncOpStatus.pending &&
              (op.nextRetryAt == null || !op.nextRetryAt!.isAfter(now)),
        )
        .toList();

    // Sort: maintain sequence order but prioritize deletes for the same record.
    ready.sort((a, b) {
      if (a.recordId == b.recordId && a.modelType == b.modelType) {
        return _typePriority(a.type).compareTo(_typePriority(b.type));
      }
      return a.sequenceNumber.compareTo(b.sequenceNumber);
    });

    final batch = ready.take(limit).toList();

    // Mark as in-flight.
    for (final op in batch) {
      final idx = _queue.indexOf(op);
      _queue[idx] = op.copyWith(status: SyncOpStatus.inFlight);
    }

    return batch;
  }

  // ---------------------------------------------------------------------------
  // Complete / Fail / Conflict
  // ---------------------------------------------------------------------------

  /// Mark an operation as successfully synced. Removes it from the queue.
  void complete(String operationId) {
    _queue.removeWhere((op) => op.id == operationId);
  }

  /// Mark an operation as failed.
  ///
  /// The operation is returned to [SyncOpStatus.pending] with an incremented
  /// retry count and a backoff-derived [SyncOperation.nextRetryAt].
  /// If the new retry count exceeds [SyncProtocol.maxRetries], the operation
  /// is moved to [SyncOpStatus.deadLetter] instead.
  void fail(String operationId, {String? errorMessage}) {
    final idx = _queue.indexWhere((op) => op.id == operationId);
    if (idx == -1) return;

    final op = _queue[idx];
    final newRetryCount = op.retryCount + 1;

    if (newRetryCount > _protocol.maxRetries) {
      _queue[idx] = op.copyWith(
        status: SyncOpStatus.deadLetter,
        retryCount: newRetryCount,
        errorMessage: errorMessage,
      );
    } else {
      final delay = _protocol.getRetryDelay(newRetryCount);
      _queue[idx] = op.copyWith(
        status: SyncOpStatus.pending,
        retryCount: newRetryCount,
        nextRetryAt: DateTime.now().toUtc().add(delay),
        errorMessage: errorMessage,
      );
    }
  }

  /// Mark an operation as conflicted.
  void markConflicted(String operationId, {String? errorMessage}) {
    final idx = _queue.indexWhere((op) => op.id == operationId);
    if (idx == -1) return;
    _queue[idx] = _queue[idx].copyWith(
      status: SyncOpStatus.conflicted,
      errorMessage: errorMessage,
    );
  }

  // ---------------------------------------------------------------------------
  // Recovery
  // ---------------------------------------------------------------------------

  /// Reset all in-flight operations back to pending.
  ///
  /// Call this on app restart to recover operations that were in-flight when
  /// the app was killed.
  void resetInFlight() {
    for (var i = 0; i < _queue.length; i++) {
      if (_queue[i].status == SyncOpStatus.inFlight) {
        _queue[i] = _queue[i].copyWith(status: SyncOpStatus.pending);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Query
  // ---------------------------------------------------------------------------

  /// Get all operations with a given [status].
  List<SyncOperation> getByStatus(SyncOpStatus status) {
    return _queue.where((op) => op.status == status).toList();
  }

  /// All pending operations.
  List<SyncOperation> get pending => getByStatus(SyncOpStatus.pending);

  /// All dead-letter operations.
  List<SyncOperation> get deadLetter => getByStatus(SyncOpStatus.deadLetter);

  /// All conflicted operations.
  List<SyncOperation> get conflicted => getByStatus(SyncOpStatus.conflicted);

  /// Total queue length (all statuses).
  int get length => _queue.length;

  /// Number of pending operations.
  int get pendingCount => pending.length;

  /// Whether the queue is empty.
  bool get isEmpty => _queue.isEmpty;

  /// Whether the queue is not empty.
  bool get isNotEmpty => _queue.isNotEmpty;

  /// Get a snapshot of all operations (unmodifiable).
  List<SyncOperation> get all => List.unmodifiable(_queue);

  // ---------------------------------------------------------------------------
  // Removal
  // ---------------------------------------------------------------------------

  /// Remove an operation by [operationId].
  void remove(String operationId) {
    _queue.removeWhere((op) => op.id == operationId);
  }

  /// Remove all operations for a specific record.
  void removeForRecord(String modelType, String recordId) {
    _queue.removeWhere(
      (op) => op.modelType == modelType && op.recordId == recordId,
    );
  }

  /// Clear the entire queue.
  void clear() {
    _queue.clear();
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  /// Priority for operation types (lower value = higher priority).
  int _typePriority(OperationType type) {
    switch (type) {
      case OperationType.delete:
        return 0;
      case OperationType.update:
        return 1;
      case OperationType.create:
        return 2;
    }
  }
}
