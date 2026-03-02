import 'dart:async';

import 'package:uuid/uuid.dart';

import '../backend/backend_adapter.dart';
import '../backend/sync_protocol.dart';
import '../conflict/conflict_log.dart';
import '../conflict/conflict_resolver.dart';
import '../model/annotations.dart';
import 'operation_queue.dart';
import 'sync_operation.dart';
import 'sync_status.dart';

// ---------------------------------------------------------------------------
// Result classes
// ---------------------------------------------------------------------------

/// Summary of a push cycle.
class PushSummary {
  /// Number of operations accepted by the server.
  final int accepted;

  /// Number of operations rejected by the server.
  final int rejected;

  /// Number of operations that conflicted with the server version.
  final int conflicted;

  /// Number of conflicted operations that were automatically resolved.
  final int resolved;

  const PushSummary({
    this.accepted = 0,
    this.rejected = 0,
    this.conflicted = 0,
    this.resolved = 0,
  });

  /// Total number of operations processed in this push.
  int get total => accepted + rejected + conflicted;

  @override
  String toString() =>
      'PushSummary(accepted: $accepted, rejected: $rejected, '
      'conflicted: $conflicted, resolved: $resolved)';
}

/// Summary of a pull cycle.
class PullSummary {
  /// The model type that was pulled.
  final String modelType;

  /// Number of remote changes received.
  final int applied;

  const PullSummary({required this.modelType, this.applied = 0});

  @override
  String toString() => 'PullSummary(modelType: $modelType, applied: $applied)';
}

/// Result of a full push+pull sync cycle.
class SyncResult {
  final PushSummary pushSummary;
  final List<PullSummary> pullSummaries;

  const SyncResult({required this.pushSummary, required this.pullSummaries});

  @override
  String toString() => 'SyncResult(push: $pushSummary, pulls: $pullSummaries)';
}

// ---------------------------------------------------------------------------
// SyncEngine
// ---------------------------------------------------------------------------

/// Orchestrates push/pull synchronisation between local storage and a remote
/// backend.
///
/// The engine dequeues pending operations from an [OperationQueue], pushes them
/// to the backend via a [BackendAdapter], and pulls remote changes back. It
/// tracks sync status through a [SyncStatusNotifier] and supports
/// pause/resume, debounced auto-sync, and connectivity-aware scheduling.
///
/// When a [ConflictResolverFactory] is provided, the engine will attempt to
/// automatically resolve conflicts during push using the configured strategy.
class SyncEngine {
  final BackendAdapter _adapter;
  final OperationQueue _queue;
  final SyncStatusNotifier _statusNotifier;
  final SyncProtocol _protocol;
  final Duration _debounceDuration;

  /// Conflict resolution infrastructure.
  final ConflictResolverFactory? _resolverFactory;
  final ConflictLog _conflictLog;
  final ConflictStrategy _defaultConflictStrategy;
  final Map<String, ConflictStrategy> _modelConflictStrategies;

  /// Base versions for three-way merge.
  ///
  /// Keyed by `"$modelType:$recordId"`. Updated on accepted pushes and
  /// applied pulls.
  final Map<String, Map<String, dynamic>> _baseVersions = {};

  /// Registered model types that the engine will pull during a full sync.
  final List<String> _modelTypes = [];

  /// Per-model-type last-sync timestamps used as the `since` parameter when
  /// pulling changes.
  final Map<String, DateTime> _lastSyncTimestamps = {};

  /// Whether the engine believes the device is currently online.
  bool _isOnline = true;

  /// Whether sync is paused by the user.
  bool _isPaused = false;

  /// Whether a sync cycle is currently in progress (re-entrancy guard).
  bool _isSyncing = false;

  /// Whether a sync was requested while a cycle was already running.
  bool _pendingSyncRequest = false;

  /// The model type requested for the deferred sync, if any.
  String? _pendingSyncModelType;

  /// Timer for debounced [onLocalWrite] calls.
  Timer? _debounceTimer;

  /// Rate-limit timer: when the backend signals `retryAfter`, we must wait.
  Timer? _rateLimitTimer;
  bool _isRateLimited = false;

  /// Whether [dispose] has been called.
  bool _disposed = false;

  static const _uuid = Uuid();

  /// Creates a [SyncEngine].
  ///
  /// [adapter] is the backend connection used for push/pull.
  /// [queue] holds local operations waiting to be synced.
  /// [statusNotifier] receives status updates.
  /// [protocol] defines batching and retry semantics (defaults apply).
  /// [debounceDuration] controls the delay for [onLocalWrite].
  /// [modelTypes] is the initial set of model types to sync.
  /// [resolverFactory] maps conflict strategies to resolver instances.
  /// [conflictLog] stores conflict resolution audit records.
  /// [defaultConflictStrategy] is used when no per-model override is set.
  /// [modelConflictStrategies] maps model types to their conflict strategy.
  SyncEngine({
    required BackendAdapter adapter,
    required OperationQueue queue,
    required SyncStatusNotifier statusNotifier,
    SyncProtocol? protocol,
    Duration debounceDuration = const Duration(milliseconds: 500),
    List<String> modelTypes = const [],
    ConflictResolverFactory? resolverFactory,
    ConflictLog? conflictLog,
    ConflictStrategy defaultConflictStrategy = ConflictStrategy.lastWriteWins,
    Map<String, ConflictStrategy>? modelConflictStrategies,
  }) : _adapter = adapter,
       _queue = queue,
       _statusNotifier = statusNotifier,
       _protocol = protocol ?? const SyncProtocol(),
       _debounceDuration = debounceDuration,
       _resolverFactory = resolverFactory,
       _conflictLog = conflictLog ?? ConflictLog(),
       _defaultConflictStrategy = defaultConflictStrategy,
       _modelConflictStrategies = modelConflictStrategies ?? {} {
    _modelTypes.addAll(modelTypes);
  }

  // -------------------------------------------------------------------------
  // Public getters
  // -------------------------------------------------------------------------

  /// Whether the engine is currently executing a sync cycle.
  bool get isSyncing => _isSyncing;

  /// Whether sync is paused.
  bool get isPaused => _isPaused;

  /// Whether the engine believes the device is online.
  bool get isOnline => _isOnline;

  /// The registered model types.
  List<String> get modelTypes => List.unmodifiable(_modelTypes);

  /// The last-sync timestamps per model type.
  Map<String, DateTime> get lastSyncTimestamps =>
      Map.unmodifiable(_lastSyncTimestamps);

  /// The conflict audit log.
  ConflictLog get conflictLog => _conflictLog;

  /// The base versions tracked for three-way merge.
  Map<String, Map<String, dynamic>> get baseVersions =>
      Map.unmodifiable(_baseVersions);

  // -------------------------------------------------------------------------
  // Registration
  // -------------------------------------------------------------------------

  /// Register a model type so that [sync] will include it in the pull phase.
  void registerModelType(String modelType) {
    if (!_modelTypes.contains(modelType)) {
      _modelTypes.add(modelType);
    }
  }

  // -------------------------------------------------------------------------
  // Base version management
  // -------------------------------------------------------------------------

  /// Store a base version for a record.
  void setBaseVersion(
    String modelType,
    String recordId,
    Map<String, dynamic> data,
  ) {
    _baseVersions['$modelType:$recordId'] = Map<String, dynamic>.from(data);
  }

  /// Get the base version for a record, if available.
  Map<String, dynamic>? getBaseVersion(String modelType, String recordId) {
    return _baseVersions['$modelType:$recordId'];
  }

  // -------------------------------------------------------------------------
  // Full sync cycle
  // -------------------------------------------------------------------------

  /// Execute a full push-then-pull sync cycle.
  ///
  /// If [modelType] is provided, only that type is pulled; otherwise all
  /// registered model types are pulled. Push always sends everything in the
  /// queue regardless.
  ///
  /// Returns a [SyncResult] with push and pull summaries.
  ///
  /// If the engine is paused, the request is queued and will execute on
  /// [resumeSync]. If a sync is already in progress, the request is deferred
  /// and will execute once the current cycle finishes (re-entrancy protection).
  Future<SyncResult> sync({String? modelType}) async {
    // If paused, queue the request and return an empty result.
    if (_isPaused) {
      _pendingSyncRequest = true;
      _pendingSyncModelType = modelType;
      return const SyncResult(pushSummary: PushSummary(), pullSummaries: []);
    }

    // Re-entrancy guard: if already syncing, defer.
    if (_isSyncing) {
      _pendingSyncRequest = true;
      _pendingSyncModelType = modelType;
      return const SyncResult(pushSummary: PushSummary(), pullSummaries: []);
    }

    _isSyncing = true;

    try {
      // Update status to syncing.
      _updateStatus((s) => s.copyWith(state: SyncState.syncing));

      // --- Push phase ---
      final pushSummary = await push(modelType: modelType);

      // --- Pull phase ---
      final pullSummaries = <PullSummary>[];
      final typesToPull = modelType != null
          ? [modelType]
          : List<String>.from(_modelTypes);

      for (final type in typesToPull) {
        final pullSummary = await pull(modelType: type);
        pullSummaries.add(pullSummary);
      }

      // Update status to synced.
      _updateStatus(
        (s) => s.copyWith(
          state: SyncState.synced,
          lastSyncedAt: DateTime.now().toUtc(),
          pendingOperations: _queue.pendingCount,
        ),
      );

      final result = SyncResult(
        pushSummary: pushSummary,
        pullSummaries: pullSummaries,
      );

      return result;
    } on TimeoutException catch (e) {
      _updateStatus(
        (s) => s.copyWith(
          state: SyncState.error,
          errorMessage: 'Timeout: ${e.message}',
          pendingOperations: _queue.pendingCount,
        ),
      );
      rethrow;
    } catch (e) {
      _updateStatus(
        (s) => s.copyWith(
          state: SyncState.error,
          errorMessage: e.toString(),
          pendingOperations: _queue.pendingCount,
        ),
      );
      rethrow;
    } finally {
      _isSyncing = false;

      // If a sync was requested while we were busy, run it now.
      if (_pendingSyncRequest) {
        _pendingSyncRequest = false;
        final deferredModelType = _pendingSyncModelType;
        _pendingSyncModelType = null;
        // Fire-and-forget: the caller of the deferred sync already got an
        // empty result; the deferred sync runs in the background.
        unawaited(sync(modelType: deferredModelType));
      }
    }
  }

  // -------------------------------------------------------------------------
  // Push
  // -------------------------------------------------------------------------

  /// Push pending operations to the backend.
  ///
  /// Dequeues operations in batches (respecting [SyncProtocol.maxBatchSize]),
  /// sends them via [BackendAdapter.push], and processes the results.
  ///
  /// When a [ConflictResolverFactory] is configured, conflicted operations are
  /// automatically resolved and re-queued with the resolved payload. If
  /// resolution fails (unresolved), the operation is marked as conflicted.
  Future<PushSummary> push({String? modelType}) async {
    if (!_isOnline) {
      _updateStatus(
        (s) => s.copyWith(
          state: SyncState.offline,
          pendingOperations: _queue.pendingCount,
        ),
      );
      return const PushSummary();
    }

    if (_isRateLimited) {
      return const PushSummary();
    }

    var totalAccepted = 0;
    var totalRejected = 0;
    var totalConflicted = 0;
    var totalResolved = 0;

    // Index batch operations by id for conflict resolution lookups.
    final batchOpsById = <String, SyncOperation>{};

    // Keep pushing batches until the queue is drained (or we hit a stopping
    // condition like rate-limiting or going offline).
    while (true) {
      final batch = _queue.dequeue(batchSize: _protocol.maxBatchSize);

      if (batch.isEmpty) break;

      // Build lookup map for this batch.
      batchOpsById.clear();
      for (final op in batch) {
        batchOpsById[op.id] = op;
      }

      try {
        final results = await _adapter.push(batch);

        Duration? retryAfter;

        for (final result in results) {
          switch (result.status) {
            case PushStatus.accepted:
              _queue.complete(result.operationId);
              // Update base version on accepted push.
              final acceptedOp = batchOpsById[result.operationId];
              if (acceptedOp != null) {
                setBaseVersion(
                  acceptedOp.modelType,
                  acceptedOp.recordId,
                  acceptedOp.payload,
                );
              }
              totalAccepted++;
              break;
            case PushStatus.rejected:
              _queue.fail(
                result.operationId,
                errorMessage: result.errorMessage,
              );
              totalRejected++;
              break;
            case PushStatus.conflicted:
              final originalOp = batchOpsById[result.operationId];
              if (_resolverFactory != null &&
                  originalOp != null &&
                  result.serverVersion != null) {
                // Attempt automatic conflict resolution.
                final resolved = await _resolveConflict(
                  operation: originalOp,
                  serverData: result.serverVersion!,
                );
                if (resolved) {
                  totalResolved++;
                } else {
                  _queue.markConflicted(
                    result.operationId,
                    errorMessage: result.errorMessage,
                  );
                  totalConflicted++;
                }
              } else {
                // No resolver factory or no server version: mark conflicted.
                _queue.markConflicted(
                  result.operationId,
                  errorMessage: result.errorMessage,
                );
                totalConflicted++;
              }
              break;
          }

          // Capture rate-limit signal.
          if (result.retryAfter != null) {
            if (retryAfter == null || result.retryAfter! > retryAfter) {
              retryAfter = result.retryAfter;
            }
          }
        }

        // Update status with pending count and any new conflicts.
        final conflictedRecords = _queue.conflicted
            .map((op) => op.recordId)
            .toList();
        _updateStatus(
          (s) => s.copyWith(
            pendingOperations: _queue.pendingCount,
            conflictedRecords: conflictedRecords,
          ),
        );

        // Honour rate limiting.
        if (retryAfter != null) {
          _isRateLimited = true;
          _rateLimitTimer?.cancel();
          _rateLimitTimer = Timer(retryAfter, () {
            _isRateLimited = false;
          });
          break; // Stop pushing until rate limit expires.
        }
      } catch (e) {
        // On network/backend error, mark the batch operations as failed and
        // set error status.
        for (final op in batch) {
          _queue.fail(op.id, errorMessage: e.toString());
        }

        _updateStatus(
          (s) => s.copyWith(
            state: SyncState.error,
            errorMessage: e.toString(),
            pendingOperations: _queue.pendingCount,
          ),
        );

        // Stop pushing on error.
        break;
      }
    }

    return PushSummary(
      accepted: totalAccepted,
      rejected: totalRejected,
      conflicted: totalConflicted,
      resolved: totalResolved,
    );
  }

  // -------------------------------------------------------------------------
  // Pull
  // -------------------------------------------------------------------------

  /// Pull remote changes for a specific [modelType].
  ///
  /// Returns a [PullSummary] with the count of changes received. The caller
  /// is responsible for applying the changes to local storage; this method
  /// collects them.
  ///
  /// Handles paginated pulls (the backend may return `hasMore = true`).
  Future<PullSummary> pull({required String modelType}) async {
    if (!_isOnline) {
      _updateStatus(
        (s) => s.copyWith(
          state: SyncState.offline,
          pendingOperations: _queue.pendingCount,
        ),
      );
      return PullSummary(modelType: modelType);
    }

    final since =
        _lastSyncTimestamps[modelType] ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    var totalApplied = 0;
    var currentSince = since;
    var hasMore = true;

    try {
      while (hasMore) {
        final pullResult = await _adapter.pull(
          modelType: modelType,
          since: currentSince,
        );

        // Update base versions for pulled changes.
        for (final change in pullResult.changes) {
          if (change.type != OperationType.delete) {
            setBaseVersion(change.modelType, change.recordId, change.data);
          }
        }

        totalApplied += pullResult.changes.length;
        hasMore = pullResult.hasMore;

        // Advance the cursor for the next page.
        if (hasMore) {
          currentSince = pullResult.serverTimestamp;
        }

        // Update the last sync timestamp on success.
        _lastSyncTimestamps[modelType] = pullResult.serverTimestamp;
      }

      return PullSummary(modelType: modelType, applied: totalApplied);
    } catch (e) {
      // Do NOT update lastSyncTimestamp on failure.
      // Restore the original timestamp if we had partially updated it.
      if (since == DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)) {
        _lastSyncTimestamps.remove(modelType);
      } else {
        _lastSyncTimestamps[modelType] = since;
      }

      _updateStatus(
        (s) => s.copyWith(
          state: SyncState.error,
          errorMessage: e.toString(),
          pendingOperations: _queue.pendingCount,
        ),
      );

      rethrow;
    }
  }

  // -------------------------------------------------------------------------
  // Connectivity
  // -------------------------------------------------------------------------

  /// Notify the engine of a connectivity change.
  ///
  /// When transitioning from offline to online, a sync cycle is triggered
  /// automatically.
  void onConnectivityChanged(bool isOnline) {
    final wasOffline = !_isOnline;
    _isOnline = isOnline;

    if (!isOnline) {
      _updateStatus(
        (s) => s.copyWith(
          state: SyncState.offline,
          pendingOperations: _queue.pendingCount,
        ),
      );
      return;
    }

    // Came back online: trigger sync.
    if (wasOffline && isOnline && !_isPaused) {
      unawaited(sync());
    }
  }

  // -------------------------------------------------------------------------
  // Local write (debounced)
  // -------------------------------------------------------------------------

  /// Signal that a local write occurred.
  ///
  /// The engine debounces these signals and triggers a sync after
  /// [debounceDuration] of inactivity.
  void onLocalWrite() {
    if (_isPaused) return;

    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceDuration, () {
      if (!_isPaused && !_disposed) {
        unawaited(sync());
      }
    });
  }

  // -------------------------------------------------------------------------
  // Pause / Resume
  // -------------------------------------------------------------------------

  /// Pause the sync engine.
  ///
  /// Any sync requests made while paused are queued and will execute when
  /// [resumeSync] is called.
  void pauseSync() {
    _isPaused = true;
    _updateStatus(
      (s) => s.copyWith(
        state: SyncState.paused,
        pendingOperations: _queue.pendingCount,
      ),
    );
  }

  /// Resume the sync engine.
  ///
  /// If a sync was requested while paused, it is executed now.
  void resumeSync() {
    _isPaused = false;

    if (_pendingSyncRequest) {
      _pendingSyncRequest = false;
      final deferredModelType = _pendingSyncModelType;
      _pendingSyncModelType = null;
      unawaited(sync(modelType: deferredModelType));
    }
  }

  // -------------------------------------------------------------------------
  // Dispose
  // -------------------------------------------------------------------------

  /// Release resources held by the sync engine.
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _rateLimitTimer?.cancel();
  }

  // -------------------------------------------------------------------------
  // Private helpers
  // -------------------------------------------------------------------------

  /// Convenience wrapper for updating the sync status.
  void _updateStatus(SyncStatus Function(SyncStatus current) updater) {
    if (!_disposed) {
      _statusNotifier.update(updater);
    }
  }

  /// Attempt to resolve a conflict for a push operation.
  ///
  /// Builds a [ConflictContext], invokes the resolver, logs the result to
  /// [ConflictLog], and if resolved, removes the conflicted operation and
  /// re-queues a new one with the resolved payload.
  ///
  /// Returns `true` if the conflict was resolved and re-queued.
  Future<bool> _resolveConflict({
    required SyncOperation operation,
    required Map<String, dynamic> serverData,
  }) async {
    final strategy =
        _modelConflictStrategies[operation.modelType] ??
        _defaultConflictStrategy;

    final factory = _resolverFactory!;
    if (!factory.hasResolver(strategy)) {
      return false;
    }

    final resolver = factory.getResolver(strategy);

    final baseData = getBaseVersion(operation.modelType, operation.recordId);

    final context = ConflictContext(
      localOperation: operation,
      serverData: serverData,
      baseData: baseData,
      modelType: operation.modelType,
      recordId: operation.recordId,
    );

    final result = await resolver.resolve(context);

    // Log the conflict.
    _conflictLog.add(
      ConflictRecord(
        id: _uuid.v4(),
        modelType: operation.modelType,
        recordId: operation.recordId,
        strategy: strategy,
        outcome: result.outcome,
        localData: operation.payload,
        serverData: serverData,
        resolvedData: result.resolvedData,
        description: result.description,
        timestamp: DateTime.now().toUtc(),
      ),
    );

    if (result.outcome == ConflictOutcome.resolved &&
        result.resolvedData != null) {
      // Remove the conflicted operation and re-queue with resolved payload.
      _queue.remove(operation.id);
      final resolvedOp = operation.copyWith(
        id: _uuid.v4(),
        payload: result.resolvedData,
        status: SyncOpStatus.pending,
        retryCount: 0,
        errorMessage: null,
      );
      _queue.enqueue(resolvedOp);

      // Update base version with resolved data.
      setBaseVersion(
        operation.modelType,
        operation.recordId,
        result.resolvedData!,
      );

      return true;
    }

    return false;
  }
}
