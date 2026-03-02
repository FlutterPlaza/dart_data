import 'dart:async';

/// The current connectivity state.
enum ConnectivityState { online, offline, unknown }

/// Abstract connectivity monitor.
///
/// Subclasses implement platform-specific connectivity detection.
/// A [SimpleConnectivityMonitor] is provided for manual control (useful in tests
/// and non-Flutter environments).
abstract class ConnectivityMonitor {
  /// Current connectivity state.
  ConnectivityState get state;

  /// Whether currently online.
  bool get isOnline;

  /// Stream of connectivity state changes.
  Stream<ConnectivityState> get onStateChange;

  /// Start monitoring connectivity.
  Future<void> start();

  /// Stop monitoring connectivity.
  Future<void> stop();

  /// Dispose resources.
  void dispose();
}

/// Simple connectivity monitor with manual state control.
///
/// Useful for testing and environments where platform-specific
/// connectivity detection is not available.
class SimpleConnectivityMonitor extends ConnectivityMonitor {
  ConnectivityState _state;
  final _controller = StreamController<ConnectivityState>.broadcast();

  /// Create a [SimpleConnectivityMonitor].
  ///
  /// Defaults to [ConnectivityState.online] unless [initialState] is provided.
  SimpleConnectivityMonitor({
    ConnectivityState initialState = ConnectivityState.online,
  }) : _state = initialState;

  @override
  ConnectivityState get state => _state;

  @override
  bool get isOnline => _state == ConnectivityState.online;

  @override
  Stream<ConnectivityState> get onStateChange => _controller.stream;

  /// Manually set whether the monitor reports as online or offline.
  ///
  /// Emits a state change on [onStateChange] only if the state actually
  /// changes.
  void setOnline(bool online) {
    final newState = online
        ? ConnectivityState.online
        : ConnectivityState.offline;
    if (newState != _state) {
      _state = newState;
      if (!_controller.isClosed) {
        _controller.add(_state);
      }
    }
  }

  @override
  Future<void> start() async {
    // No-op for SimpleConnectivityMonitor.
  }

  @override
  Future<void> stop() async {
    // No-op for SimpleConnectivityMonitor.
  }

  @override
  void dispose() {
    _controller.close();
  }
}
