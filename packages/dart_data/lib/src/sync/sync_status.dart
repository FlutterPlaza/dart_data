import 'dart:async';

/// The current state of the sync engine.
enum SyncState {
  idle, // Not syncing, up to date
  syncing, // Sync in progress
  synced, // Just completed a sync
  error, // Last sync failed
  offline, // No connectivity
  paused, // User paused sync
}

/// Immutable snapshot of the current sync status.
class SyncStatus {
  final SyncState state;
  final int pendingOperations;
  final DateTime? lastSyncedAt;
  final String? errorMessage;
  final List<String> conflictedRecords; // record IDs with conflicts

  const SyncStatus({
    this.state = SyncState.idle,
    this.pendingOperations = 0,
    this.lastSyncedAt,
    this.errorMessage,
    this.conflictedRecords = const [],
  });

  SyncStatus copyWith({
    SyncState? state,
    int? pendingOperations,
    DateTime? lastSyncedAt,
    String? errorMessage,
    List<String>? conflictedRecords,
  }) {
    return SyncStatus(
      state: state ?? this.state,
      pendingOperations: pendingOperations ?? this.pendingOperations,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      errorMessage: errorMessage ?? this.errorMessage,
      conflictedRecords: conflictedRecords ?? this.conflictedRecords,
    );
  }

  @override
  String toString() =>
      'SyncStatus(state: $state, pending: $pendingOperations, lastSynced: $lastSyncedAt)';
}

/// Mutable sync status notifier that emits changes.
class SyncStatusNotifier {
  SyncStatus _status = const SyncStatus();
  final _controller = StreamController<SyncStatus>.broadcast();

  SyncStatus get current => _status;
  Stream<SyncStatus> get stream => _controller.stream;

  void update(SyncStatus Function(SyncStatus current) updater) {
    _status = updater(_status);
    if (!_controller.isClosed) {
      _controller.add(_status);
    }
  }

  void dispose() {
    _controller.close();
  }
}
