import 'dart:async';

import 'package:dart_data/src/connectivity/connectivity_monitor.dart';
import 'package:test/test.dart';

void main() {
  group('SimpleConnectivityMonitor', () {
    late SimpleConnectivityMonitor monitor;

    setUp(() {
      monitor = SimpleConnectivityMonitor();
    });

    tearDown(() {
      monitor.dispose();
    });

    test('starts as online by default', () {
      expect(monitor.state, ConnectivityState.online);
    });

    test('reports isOnline correctly', () {
      expect(monitor.isOnline, isTrue);

      monitor.setOnline(false);
      expect(monitor.isOnline, isFalse);

      monitor.setOnline(true);
      expect(monitor.isOnline, isTrue);
    });

    test('emits state change when going offline', () async {
      final states = <ConnectivityState>[];
      final subscription = monitor.onStateChange.listen(states.add);

      monitor.setOnline(false);

      await Future<void>.delayed(Duration.zero);

      expect(states, [ConnectivityState.offline]);

      await subscription.cancel();
    });

    test('emits state change when going online', () async {
      // Start offline so we can transition to online.
      monitor.setOnline(false);

      final states = <ConnectivityState>[];
      final subscription = monitor.onStateChange.listen(states.add);

      monitor.setOnline(true);

      await Future<void>.delayed(Duration.zero);

      // The first emission (offline) happened before we subscribed to states,
      // but we need to account for it being in the list since setOnline(false)
      // was called before listen. Actually, setOnline(false) was called before
      // listen, so only the online transition should be captured.
      expect(states, [ConnectivityState.online]);

      await subscription.cancel();
    });

    test('does not emit when state has not changed', () async {
      final states = <ConnectivityState>[];
      final subscription = monitor.onStateChange.listen(states.add);

      // Already online, setting online again should not emit.
      monitor.setOnline(true);

      await Future<void>.delayed(Duration.zero);

      expect(states, isEmpty);

      await subscription.cancel();
    });

    test('stream can have multiple listeners', () async {
      final states1 = <ConnectivityState>[];
      final states2 = <ConnectivityState>[];
      final sub1 = monitor.onStateChange.listen(states1.add);
      final sub2 = monitor.onStateChange.listen(states2.add);

      monitor.setOnline(false);
      monitor.setOnline(true);

      await Future<void>.delayed(Duration.zero);

      expect(states1, [ConnectivityState.offline, ConnectivityState.online]);
      expect(states2, [ConnectivityState.offline, ConnectivityState.online]);

      await sub1.cancel();
      await sub2.cancel();
    });

    test('dispose closes the stream', () async {
      monitor.dispose();

      // After dispose, the stream should be done.
      expect(monitor.onStateChange.listen((_) {}).asFuture<void>(), completes);
    });

    test('can be created with initial offline state', () {
      final offlineMonitor = SimpleConnectivityMonitor(
        initialState: ConnectivityState.offline,
      );

      expect(offlineMonitor.state, ConnectivityState.offline);
      expect(offlineMonitor.isOnline, isFalse);

      offlineMonitor.dispose();
    });
  });
}
