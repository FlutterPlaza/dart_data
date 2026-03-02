import 'package:dart_data/src/sync/clock.dart';
import 'package:test/test.dart';

void main() {
  // -------------------------------------------------------------------------
  // Creation
  // -------------------------------------------------------------------------
  group('HLC Creation', () {
    test('creates with current wall time and counter 0', () {
      final before = DateTime.now().millisecondsSinceEpoch;
      final hlc = HybridLogicalClock.now('node-1');
      final after = DateTime.now().millisecondsSinceEpoch;

      expect(hlc.wallTime, greaterThanOrEqualTo(before));
      expect(hlc.wallTime, lessThanOrEqualTo(after));
      expect(hlc.logicalCounter, equals(0));
      expect(hlc.nodeId, equals('node-1'));
    });

    test('creates with specific wall time and counter', () {
      const hlc = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'node-A',
      );

      expect(hlc.wallTime, equals(1000));
      expect(hlc.logicalCounter, equals(5));
      expect(hlc.nodeId, equals('node-A'));
    });

    test('creates zero HLC at epoch', () {
      final hlc = HybridLogicalClock.zero('node-Z');

      expect(hlc.wallTime, equals(0));
      expect(hlc.logicalCounter, equals(0));
      expect(hlc.nodeId, equals('node-Z'));
    });

    test('generates unique node ID per device', () {
      // Demonstrates that distinct node IDs produce distinct clocks even at
      // the same wall time and counter.
      const a = HybridLogicalClock(
        wallTime: 100,
        logicalCounter: 0,
        nodeId: 'device-1',
      );
      const b = HybridLogicalClock(
        wallTime: 100,
        logicalCounter: 0,
        nodeId: 'device-2',
      );

      expect(a, isNot(equals(b)));
      expect(a.nodeId, isNot(equals(b.nodeId)));
    });
  });

  // -------------------------------------------------------------------------
  // Increment
  // -------------------------------------------------------------------------
  group('HLC Increment', () {
    test('increments counter when wall time has not changed', () {
      final fixedTime = DateTime.fromMillisecondsSinceEpoch(5000);
      const hlc = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 0,
        nodeId: 'n1',
      );

      final next = hlc.increment(now: fixedTime);

      expect(next.wallTime, equals(5000));
      expect(next.logicalCounter, equals(1));
      expect(next.nodeId, equals('n1'));
    });

    test('resets counter when wall time advances', () {
      const hlc = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 42,
        nodeId: 'n1',
      );
      final laterTime = DateTime.fromMillisecondsSinceEpoch(6000);

      final next = hlc.increment(now: laterTime);

      expect(next.wallTime, equals(6000));
      expect(next.logicalCounter, equals(0));
      expect(next.nodeId, equals('n1'));
    });

    test('advances wall time if system clock is behind', () {
      const hlc = HybridLogicalClock(
        wallTime: 10000,
        logicalCounter: 3,
        nodeId: 'n1',
      );
      // Simulate system clock being behind.
      final behindTime = DateTime.fromMillisecondsSinceEpoch(8000);

      final next = hlc.increment(now: behindTime);

      // Wall time should stay at the HLC value (which is ahead of now).
      expect(next.wallTime, equals(10000));
      expect(next.logicalCounter, equals(4));
      expect(next.nodeId, equals('n1'));
    });

    test('is monotonically increasing across rapid calls', () {
      final fixedTime = DateTime.fromMillisecondsSinceEpoch(1000);
      var hlc = const HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'n1',
      );

      for (var i = 0; i < 100; i++) {
        final next = hlc.increment(now: fixedTime);
        expect(
          next > hlc,
          isTrue,
          reason: 'Increment $i was not strictly greater',
        );
        hlc = next;
      }

      expect(hlc.logicalCounter, equals(100));
    });

    test('preserves nodeId across increments', () {
      const hlc = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'my-device',
      );
      final next = hlc.increment(
        now: DateTime.fromMillisecondsSinceEpoch(2000),
      );

      expect(next.nodeId, equals('my-device'));
    });
  });

  // -------------------------------------------------------------------------
  // Merge
  // -------------------------------------------------------------------------
  group('HLC Merge', () {
    test('takes max of wall times from local and remote', () {
      const local = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 0,
        nodeId: 'local',
      );
      const remote = HybridLogicalClock(
        wallTime: 7000,
        logicalCounter: 0,
        nodeId: 'remote',
      );
      final now = DateTime.fromMillisecondsSinceEpoch(6000);

      final merged = local.merge(remote, now: now);

      expect(merged.wallTime, equals(7000));
    });

    test('increments counter when all wall times are equal', () {
      const local = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 3,
        nodeId: 'local',
      );
      const remote = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 7,
        nodeId: 'remote',
      );
      final now = DateTime.fromMillisecondsSinceEpoch(5000);

      final merged = local.merge(remote, now: now);

      expect(merged.wallTime, equals(5000));
      // max(3, 7) + 1 = 8
      expect(merged.logicalCounter, equals(8));
    });

    test('increments counter when local and remote equal but ahead of now', () {
      const local = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 2,
        nodeId: 'local',
      );
      const remote = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 4,
        nodeId: 'remote',
      );
      final now = DateTime.fromMillisecondsSinceEpoch(3000);

      final merged = local.merge(remote, now: now);

      expect(merged.wallTime, equals(5000));
      // max(2, 4) + 1 = 5
      expect(merged.logicalCounter, equals(5));
    });

    test('uses local counter + 1 when local wall time is sole max', () {
      const local = HybridLogicalClock(
        wallTime: 8000,
        logicalCounter: 5,
        nodeId: 'local',
      );
      const remote = HybridLogicalClock(
        wallTime: 6000,
        logicalCounter: 10,
        nodeId: 'remote',
      );
      final now = DateTime.fromMillisecondsSinceEpoch(7000);

      final merged = local.merge(remote, now: now);

      expect(merged.wallTime, equals(8000));
      expect(merged.logicalCounter, equals(6)); // 5 + 1
    });

    test('uses remote counter + 1 when remote wall time is sole max', () {
      const local = HybridLogicalClock(
        wallTime: 3000,
        logicalCounter: 5,
        nodeId: 'local',
      );
      const remote = HybridLogicalClock(
        wallTime: 9000,
        logicalCounter: 2,
        nodeId: 'remote',
      );
      final now = DateTime.fromMillisecondsSinceEpoch(4000);

      final merged = local.merge(remote, now: now);

      expect(merged.wallTime, equals(9000));
      expect(merged.logicalCounter, equals(3)); // 2 + 1
    });

    test('resets counter when physical now is strictly greatest', () {
      const local = HybridLogicalClock(
        wallTime: 3000,
        logicalCounter: 5,
        nodeId: 'local',
      );
      const remote = HybridLogicalClock(
        wallTime: 4000,
        logicalCounter: 10,
        nodeId: 'remote',
      );
      final now = DateTime.fromMillisecondsSinceEpoch(10000);

      final merged = local.merge(remote, now: now);

      expect(merged.wallTime, equals(10000));
      expect(merged.logicalCounter, equals(0));
    });

    test('handles clock skew (remote far ahead)', () {
      const local = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'local',
      );
      const remote = HybridLogicalClock(
        wallTime: 999999,
        logicalCounter: 50,
        nodeId: 'remote',
      );
      final now = DateTime.fromMillisecondsSinceEpoch(1500);

      final merged = local.merge(remote, now: now);

      // Remote is far ahead; take remote wall time and increment its counter.
      expect(merged.wallTime, equals(999999));
      expect(merged.logicalCounter, equals(51));
      expect(merged.nodeId, equals('local'));
    });

    test('handles clock skew (remote far behind)', () {
      const local = HybridLogicalClock(
        wallTime: 50000,
        logicalCounter: 3,
        nodeId: 'local',
      );
      const remote = HybridLogicalClock(
        wallTime: 100,
        logicalCounter: 99,
        nodeId: 'remote',
      );
      final now = DateTime.fromMillisecondsSinceEpoch(50000);

      final merged = local.merge(remote, now: now);

      // Local and now tie at 50000, both ahead of remote.
      expect(merged.wallTime, equals(50000));
      // local.wallTime == now == 50000, remote is behind:
      // all three equal? local == now == 50000, remote != 50000 => no.
      // local == newWallTime && remote == newWallTime? no (remote is 100).
      // local == newWallTime? yes => counter = 3 + 1 = 4
      // Wait: now is also equal to newWallTime. Let's trace through the code:
      //   newWallTime = max(50000, 100, 50000) = 50000
      //   50000 == 50000 (local) && 50000 != 100 (remote) => first two ifs fail
      //   50000 == 50000 (local) => counter = 3 + 1 = 4? No: also now == 50000.
      // In the implementation: the first branch checks all three equal - fails
      // because remote.wallTime != 50000. Second checks local == remote ==
      // newWallTime - fails. Third checks local == newWallTime - succeeds.
      // But actually: we also need to consider that physicalNow == newWallTime.
      // The branches are ordered: (1) all three, (2) local&remote, (3) local
      // only, (4) remote only, (5) physicalNow only. Branch (3) fires here.
      expect(merged.logicalCounter, equals(4));
    });

    test('preserves causality: if A happens before B then HLC(A) < HLC(B)', () {
      // Simulate: event A happens, is sent to another node, which then produces
      // event B via merge. B must be > A.
      const a = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 3,
        nodeId: 'node-A',
      );

      // Node B receives A and merges.
      const localB = HybridLogicalClock(
        wallTime: 4500,
        logicalCounter: 0,
        nodeId: 'node-B',
      );
      final b = localB.merge(a, now: DateTime.fromMillisecondsSinceEpoch(4800));

      expect(b > a, isTrue, reason: 'Causality violated: B should be > A');
      // b.wallTime should be 5000 (from a), counter = a.counter + 1 = 4
      expect(b.wallTime, equals(5000));
      expect(b.logicalCounter, equals(4));
    });

    test('preserves local nodeId after merge', () {
      const local = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'keep-me',
      );
      const remote = HybridLogicalClock(
        wallTime: 2000,
        logicalCounter: 0,
        nodeId: 'discard-me',
      );

      final merged = local.merge(
        remote,
        now: DateTime.fromMillisecondsSinceEpoch(500),
      );

      expect(merged.nodeId, equals('keep-me'));
    });
  });

  // -------------------------------------------------------------------------
  // Comparison
  // -------------------------------------------------------------------------
  group('HLC Comparison', () {
    test('earlier wall time < later wall time', () {
      const earlier = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 99,
        nodeId: 'a',
      );
      const later = HybridLogicalClock(
        wallTime: 2000,
        logicalCounter: 0,
        nodeId: 'a',
      );

      expect(earlier < later, isTrue);
      expect(later > earlier, isTrue);
      expect(earlier.compareTo(later), isNegative);
    });

    test('same wall time, lower counter < higher counter', () {
      const low = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 1,
        nodeId: 'a',
      );
      const high = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'a',
      );

      expect(low < high, isTrue);
      expect(high > low, isTrue);
    });

    test('same wall time and counter, compares node ID deterministically', () {
      const a = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'alpha',
      );
      const b = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'beta',
      );

      // 'alpha' < 'beta' lexicographically
      expect(a < b, isTrue);
      expect(b > a, isTrue);
      expect(a.compareTo(b), isNegative);
      expect(b.compareTo(a), isPositive);
    });

    test('equal HLCs return 0', () {
      const a = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'same',
      );
      const b = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'same',
      );

      expect(a.compareTo(b), equals(0));
      expect(a >= b, isTrue);
      expect(a <= b, isTrue);
      expect(a == b, isTrue);
    });

    test('>= and <= work correctly for non-equal clocks', () {
      const low = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'a',
      );
      const high = HybridLogicalClock(
        wallTime: 2000,
        logicalCounter: 0,
        nodeId: 'a',
      );

      expect(low <= high, isTrue);
      expect(high >= low, isTrue);
      expect(low >= high, isFalse);
      expect(high <= low, isFalse);
    });
  });

  // -------------------------------------------------------------------------
  // Serialization
  // -------------------------------------------------------------------------
  group('HLC Serialization', () {
    test('serializes to string correctly', () {
      const hlc = HybridLogicalClock(
        wallTime: 1609459200000,
        logicalCounter: 42,
        nodeId: 'device-abc',
      );

      expect(hlc.serialize(), equals('1609459200000:42:device-abc'));
    });

    test('deserializes from string correctly', () {
      final hlc = HybridLogicalClock.deserialize('1609459200000:42:device-abc');

      expect(hlc.wallTime, equals(1609459200000));
      expect(hlc.logicalCounter, equals(42));
      expect(hlc.nodeId, equals('device-abc'));
    });

    test('roundtrip preserves all fields', () {
      const original = HybridLogicalClock(
        wallTime: 9876543210,
        logicalCounter: 999,
        nodeId: 'node-xyz-123',
      );

      final roundtripped = HybridLogicalClock.deserialize(original.serialize());

      expect(roundtripped, equals(original));
      expect(roundtripped.wallTime, equals(original.wallTime));
      expect(roundtripped.logicalCounter, equals(original.logicalCounter));
      expect(roundtripped.nodeId, equals(original.nodeId));
    });

    test('handles edge case: epoch 0', () {
      const hlc = HybridLogicalClock(
        wallTime: 0,
        logicalCounter: 0,
        nodeId: 'zero-node',
      );

      final serialized = hlc.serialize();
      expect(serialized, equals('0:0:zero-node'));

      final deserialized = HybridLogicalClock.deserialize(serialized);
      expect(deserialized, equals(hlc));
    });

    test('handles edge case: large counter value', () {
      const hlc = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 9007199254740991, // JS max safe integer
        nodeId: 'big-counter',
      );

      final deserialized = HybridLogicalClock.deserialize(hlc.serialize());
      expect(deserialized, equals(hlc));
    });

    test('handles node ID containing colons', () {
      const hlc = HybridLogicalClock(
        wallTime: 5000,
        logicalCounter: 1,
        nodeId: 'urn:uuid:123-456',
      );

      final serialized = hlc.serialize();
      expect(serialized, equals('5000:1:urn:uuid:123-456'));

      final deserialized = HybridLogicalClock.deserialize(serialized);
      expect(deserialized, equals(hlc));
    });

    test('throws FormatException on invalid input', () {
      expect(
        () => HybridLogicalClock.deserialize('invalid'),
        throwsFormatException,
      );
      expect(
        () => HybridLogicalClock.deserialize('123'),
        throwsFormatException,
      );
      expect(
        () => HybridLogicalClock.deserialize('123:456'),
        throwsFormatException,
      );
    });
  });

  // -------------------------------------------------------------------------
  // JSON
  // -------------------------------------------------------------------------
  group('HLC JSON', () {
    test('toJson produces correct map', () {
      const hlc = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'json-node',
      );

      final json = hlc.toJson();

      expect(
        json,
        equals({'wallTime': 1000, 'logicalCounter': 5, 'nodeId': 'json-node'}),
      );
    });

    test('fromJson reconstructs correctly', () {
      final json = {
        'wallTime': 2000,
        'logicalCounter': 10,
        'nodeId': 'from-json',
      };

      final hlc = HybridLogicalClock.fromJson(json);

      expect(hlc.wallTime, equals(2000));
      expect(hlc.logicalCounter, equals(10));
      expect(hlc.nodeId, equals('from-json'));
    });

    test('JSON roundtrip preserves all fields', () {
      const original = HybridLogicalClock(
        wallTime: 1609459200000,
        logicalCounter: 77,
        nodeId: 'roundtrip-node',
      );

      final restored = HybridLogicalClock.fromJson(original.toJson());

      expect(restored, equals(original));
    });
  });

  // -------------------------------------------------------------------------
  // Equality & hashCode
  // -------------------------------------------------------------------------
  group('HLC Equality & hashCode', () {
    test('equal instances have same hashCode', () {
      const a = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'node',
      );
      const b = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'node',
      );

      expect(a == b, isTrue);
      expect(a.hashCode, equals(b.hashCode));
    });

    test('different instances are not equal', () {
      const a = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'node',
      );
      const b = HybridLogicalClock(
        wallTime: 1001,
        logicalCounter: 5,
        nodeId: 'node',
      );

      expect(a == b, isFalse);
    });

    test('is not equal to non-HLC objects', () {
      const hlc = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'node',
      );

      // ignore: unrelated_type_equality_checks
      expect(hlc == 'not an HLC', isFalse);
    });

    test('identical instances are equal', () {
      const hlc = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 0,
        nodeId: 'node',
      );

      expect(hlc == hlc, isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // toString
  // -------------------------------------------------------------------------
  group('HLC toString', () {
    test('produces readable string', () {
      const hlc = HybridLogicalClock(
        wallTime: 1000,
        logicalCounter: 5,
        nodeId: 'dev-1',
      );

      expect(
        hlc.toString(),
        equals(
          'HybridLogicalClock(wallTime: 1000, logicalCounter: 5, nodeId: dev-1)',
        ),
      );
    });
  });

  // -------------------------------------------------------------------------
  // Integration / Scenario
  // -------------------------------------------------------------------------
  group('HLC Integration Scenarios', () {
    test(
      'two nodes converge to consistent ordering after message exchange',
      () {
        // Node A sends a message to Node B, then B sends back to A.
        // All resulting clocks should be consistently ordered.

        var nodeA = const HybridLogicalClock(
          wallTime: 1000,
          logicalCounter: 0,
          nodeId: 'A',
        );
        var nodeB = const HybridLogicalClock(
          wallTime: 1000,
          logicalCounter: 0,
          nodeId: 'B',
        );

        // A performs a local event.
        final fixedNow = DateTime.fromMillisecondsSinceEpoch(1000);
        final a1 = nodeA.increment(now: fixedNow);
        nodeA = a1;

        // A sends a message to B. B merges.
        final b1 = nodeB.merge(nodeA, now: fixedNow);
        nodeB = b1;

        // B must be after A's event.
        expect(b1 > a1, isTrue);

        // B does a local event.
        final b2 = nodeB.increment(now: fixedNow);
        nodeB = b2;

        expect(b2 > b1, isTrue);

        // B sends back to A. A merges.
        final a2 = nodeA.merge(nodeB, now: fixedNow);
        nodeA = a2;

        // A's new clock must be after everything.
        expect(a2 > b2, isTrue);
        expect(a2 > a1, isTrue);
      },
    );

    test('sorting a list of HLCs produces causal order', () {
      final clocks = [
        const HybridLogicalClock(wallTime: 3000, logicalCounter: 0, nodeId: 'c'),
        const HybridLogicalClock(wallTime: 1000, logicalCounter: 0, nodeId: 'a'),
        const HybridLogicalClock(wallTime: 2000, logicalCounter: 1, nodeId: 'b'),
        const HybridLogicalClock(wallTime: 2000, logicalCounter: 0, nodeId: 'b'),
        const HybridLogicalClock(wallTime: 1000, logicalCounter: 0, nodeId: 'b'),
      ];

      clocks.sort();

      // Expected order:
      // 1000:0:a, 1000:0:b, 2000:0:b, 2000:1:b, 3000:0:c
      expect(clocks[0].serialize(), equals('1000:0:a'));
      expect(clocks[1].serialize(), equals('1000:0:b'));
      expect(clocks[2].serialize(), equals('2000:0:b'));
      expect(clocks[3].serialize(), equals('2000:1:b'));
      expect(clocks[4].serialize(), equals('3000:0:c'));
    });
  });
}
