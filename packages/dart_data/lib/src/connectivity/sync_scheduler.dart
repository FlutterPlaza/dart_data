import 'dart:async';

import 'connectivity_monitor.dart';

/// Configuration for the sync scheduler.
class SyncSchedulerConfig {
  /// Whether to auto-sync when connectivity changes from offline to online.
  final bool syncOnConnectivityChange;

  /// Whether to auto-sync after local writes (debounced).
  final bool syncOnLocalWrite;

  /// Debounce duration for local write triggers.
  final Duration writeDebounceDuration;

  /// Whether to sync periodically.
  final bool periodicSync;

  /// Period for periodic sync (if enabled).
  final Duration periodicSyncInterval;

  const SyncSchedulerConfig({
    this.syncOnConnectivityChange = true,
    this.syncOnLocalWrite = true,
    this.writeDebounceDuration = const Duration(milliseconds: 500),
    this.periodicSync = false,
    this.periodicSyncInterval = const Duration(minutes: 5),
  });
}

/// Schedules sync operations based on various triggers.
///
/// The scheduler monitors connectivity changes, local writes, and periodic
/// timers to determine when sync should occur. It calls the provided
/// [onSyncRequested] callback when a sync should be triggered.
///
/// The scheduler respects pause/resume and deduplicates rapid triggers.
class SyncScheduler {
  final ConnectivityMonitor _connectivityMonitor;
  final void Function() _onSyncRequested;
  final SyncSchedulerConfig _config;

  bool _isPaused = false;
  bool _isRunning = false;
  bool _pendingDuringPause = false;

  StreamSubscription<ConnectivityState>? _connectivitySubscription;
  Timer? _debounceTimer;
  Timer? _periodicTimer;

  /// Track the previous connectivity state to detect offline-to-online
  /// transitions.
  ConnectivityState? _previousConnectivityState;

  /// Create a SyncScheduler.
  SyncScheduler({
    required ConnectivityMonitor connectivityMonitor,
    required void Function() onSyncRequested,
    SyncSchedulerConfig config = const SyncSchedulerConfig(),
  }) : _connectivityMonitor = connectivityMonitor,
       _onSyncRequested = onSyncRequested,
       _config = config;

  /// Whether the scheduler is currently paused.
  bool get isPaused => _isPaused;

  /// Whether the scheduler is currently running.
  bool get isRunning => _isRunning;

  /// Start the scheduler (begins listening to triggers).
  void start() {
    if (_isRunning) return;
    _isRunning = true;

    // Capture the current connectivity state so we can detect transitions.
    _previousConnectivityState = _connectivityMonitor.state;

    // Listen to connectivity changes.
    if (_config.syncOnConnectivityChange) {
      _connectivitySubscription = _connectivityMonitor.onStateChange.listen(
        _onConnectivityChange,
      );
    }

    // Start periodic timer if configured.
    if (_config.periodicSync) {
      _startPeriodicTimer();
    }
  }

  /// Stop the scheduler (stops all triggers).
  void stop() {
    if (!_isRunning) return;
    _isRunning = false;

    _connectivitySubscription?.cancel();
    _connectivitySubscription = null;

    _debounceTimer?.cancel();
    _debounceTimer = null;

    _periodicTimer?.cancel();
    _periodicTimer = null;

    _previousConnectivityState = null;
  }

  /// Pause sync scheduling. Triggers are recorded but not executed.
  void pause() {
    _isPaused = true;
  }

  /// Resume sync scheduling. If triggers occurred during pause, sync once.
  void resume() {
    _isPaused = false;
    if (_pendingDuringPause) {
      _pendingDuringPause = false;
      _onSyncRequested();
    }
  }

  /// Notify the scheduler that a local write occurred.
  /// Will trigger sync after debounce period (if configured).
  void notifyLocalWrite() {
    if (!_isRunning || !_config.syncOnLocalWrite) return;

    // Cancel any existing debounce timer and start a new one.
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_config.writeDebounceDuration, () {
      _triggerSync();
    });
  }

  /// Dispose all resources.
  void dispose() {
    stop();
  }

  // -- Private helpers --

  void _onConnectivityChange(ConnectivityState newState) {
    // Trigger sync only when transitioning from offline (or unknown) to online.
    final wasOffline = _previousConnectivityState != ConnectivityState.online;
    _previousConnectivityState = newState;

    if (wasOffline && newState == ConnectivityState.online) {
      _triggerSync();
    }
  }

  void _startPeriodicTimer() {
    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(_config.periodicSyncInterval, (_) {
      _triggerSync();
    });
  }

  void _triggerSync() {
    if (_isPaused) {
      _pendingDuringPause = true;
      return;
    }
    _onSyncRequested();
  }
}
