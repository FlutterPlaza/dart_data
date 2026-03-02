import 'dart:async';

/// Manages a group of stream subscriptions for easy bulk disposal.
///
/// Useful when a widget or controller watches multiple records and
/// needs to cancel all subscriptions on dispose.
///
/// Usage:
/// ```dart
/// final group = WatchGroup();
/// group.add(repository.watch('id-1').listen(handleUpdate));
/// group.add(repository.watchAll().listen(handleList));
///
/// // Later, cancel everything:
/// await group.dispose();
/// ```
class WatchGroup {
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  /// Add a subscription to this group.
  void add(StreamSubscription<dynamic> subscription) {
    _subscriptions.add(subscription);
  }

  /// Cancel all subscriptions in this group and clear the list.
  Future<void> dispose() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
  }

  /// Number of active subscriptions.
  int get length => _subscriptions.length;

  /// Whether there are any active subscriptions.
  bool get isEmpty => _subscriptions.isEmpty;

  /// Whether there is at least one active subscription.
  bool get isNotEmpty => _subscriptions.isNotEmpty;
}
