/// A Hybrid Logical Clock (HLC) implementation for distributed systems.
///
/// HLC combines physical wall-clock time with a logical counter to provide
/// causally-ordered, globally-unique timestamps without requiring synchronized
/// clocks across nodes. This is essential for conflict-free offline-first
/// synchronization.
///
/// Based on the paper:
/// "Logical Physical Clocks and Consistent Snapshots in Globally Distributed
/// Databases" by Kulkarni et al. (2014).
class HybridLogicalClock implements Comparable<HybridLogicalClock> {
  /// Physical wall-clock time in milliseconds since Unix epoch.
  final int wallTime;

  /// Logical counter that disambiguates events sharing the same [wallTime].
  ///
  /// Resets to 0 when [wallTime] advances; increments monotonically otherwise.
  final int logicalCounter;

  /// Unique identifier for the node (device) that generated this clock value.
  final String nodeId;

  /// Creates an HLC with explicit values.
  const HybridLogicalClock({
    required this.wallTime,
    required this.logicalCounter,
    required this.nodeId,
  });

  /// Creates an HLC initialized to the current wall-clock time with counter 0.
  factory HybridLogicalClock.now(String nodeId) {
    return HybridLogicalClock(
      wallTime: DateTime.now().millisecondsSinceEpoch,
      logicalCounter: 0,
      nodeId: nodeId,
    );
  }

  /// Creates an HLC at the epoch (wall time 0, counter 0).
  factory HybridLogicalClock.zero(String nodeId) {
    return HybridLogicalClock(wallTime: 0, logicalCounter: 0, nodeId: nodeId);
  }

  /// Produces a new HLC that is guaranteed to be strictly greater than this one.
  ///
  /// If [now] is provided it is used instead of [DateTime.now] for the current
  /// physical time. This is primarily useful for testing.
  ///
  /// Algorithm:
  /// - `newWallTime = max(wallTime, now)`
  /// - If `newWallTime > wallTime` the counter resets to 0.
  /// - Otherwise the counter increments by 1.
  HybridLogicalClock increment({DateTime? now}) {
    final physicalNow = (now ?? DateTime.now()).millisecondsSinceEpoch;

    final newWallTime = wallTime > physicalNow ? wallTime : physicalNow;

    final newCounter = newWallTime > wallTime ? 0 : logicalCounter + 1;

    return HybridLogicalClock(
      wallTime: newWallTime,
      logicalCounter: newCounter,
      nodeId: nodeId,
    );
  }

  /// Merges this (local) clock with a [remote] clock, producing a new HLC that
  /// is strictly greater than both.
  ///
  /// If [now] is provided it is used instead of [DateTime.now] for the current
  /// physical time. This is primarily useful for testing.
  ///
  /// Algorithm:
  /// - `newWallTime = max(wallTime, remote.wallTime, now)`
  /// - Counter is derived from whichever source(s) contributed the max wall
  ///   time, ensuring monotonic progress.
  HybridLogicalClock merge(HybridLogicalClock remote, {DateTime? now}) {
    final physicalNow = (now ?? DateTime.now()).millisecondsSinceEpoch;

    // Determine the new wall time as the maximum of all three sources.
    int newWallTime = wallTime;
    if (remote.wallTime > newWallTime) newWallTime = remote.wallTime;
    if (physicalNow > newWallTime) newWallTime = physicalNow;

    // Determine the new logical counter.
    int newCounter;

    if (newWallTime == wallTime &&
        newWallTime == remote.wallTime &&
        newWallTime == physicalNow) {
      // All three are equal: take the max counter from local/remote and add 1.
      final maxCounter = logicalCounter > remote.logicalCounter
          ? logicalCounter
          : remote.logicalCounter;
      newCounter = maxCounter + 1;
    } else if (newWallTime == wallTime && newWallTime == remote.wallTime) {
      // Local and remote share the max wall time (physical is behind).
      final maxCounter = logicalCounter > remote.logicalCounter
          ? logicalCounter
          : remote.logicalCounter;
      newCounter = maxCounter + 1;
    } else if (newWallTime == wallTime) {
      // Local wall time is the sole maximum.
      newCounter = logicalCounter + 1;
    } else if (newWallTime == remote.wallTime) {
      // Remote wall time is the sole maximum.
      newCounter = remote.logicalCounter + 1;
    } else {
      // Physical now is strictly the greatest: reset counter.
      newCounter = 0;
    }

    return HybridLogicalClock(
      wallTime: newWallTime,
      logicalCounter: newCounter,
      nodeId: nodeId,
    );
  }

  // ---------------------------------------------------------------------------
  // Comparison
  // ---------------------------------------------------------------------------

  /// Compares two HLCs.
  ///
  /// Ordering is determined first by [wallTime], then by [logicalCounter], and
  /// finally by [nodeId] (lexicographic) for a fully deterministic total order.
  @override
  int compareTo(HybridLogicalClock other) {
    if (wallTime != other.wallTime) {
      return wallTime.compareTo(other.wallTime);
    }
    if (logicalCounter != other.logicalCounter) {
      return logicalCounter.compareTo(other.logicalCounter);
    }
    return nodeId.compareTo(other.nodeId);
  }

  bool operator >(HybridLogicalClock other) => compareTo(other) > 0;

  bool operator <(HybridLogicalClock other) => compareTo(other) < 0;

  bool operator >=(HybridLogicalClock other) => compareTo(other) >= 0;

  bool operator <=(HybridLogicalClock other) => compareTo(other) <= 0;

  // ---------------------------------------------------------------------------
  // Serialization
  // ---------------------------------------------------------------------------

  /// Serializes to a colon-separated string: `"wallTime:logicalCounter:nodeId"`.
  String serialize() => '$wallTime:$logicalCounter:$nodeId';

  /// Deserializes from the colon-separated format produced by [serialize].
  ///
  /// The [nodeId] portion may itself contain colons; only the first two colons
  /// are treated as delimiters.
  factory HybridLogicalClock.deserialize(String s) {
    final firstColon = s.indexOf(':');
    if (firstColon == -1) {
      throw FormatException('Invalid HLC string (missing first colon): $s');
    }
    final secondColon = s.indexOf(':', firstColon + 1);
    if (secondColon == -1) {
      throw FormatException('Invalid HLC string (missing second colon): $s');
    }

    final wallTime = int.parse(s.substring(0, firstColon));
    final logicalCounter = int.parse(s.substring(firstColon + 1, secondColon));
    final nodeId = s.substring(secondColon + 1);

    return HybridLogicalClock(
      wallTime: wallTime,
      logicalCounter: logicalCounter,
      nodeId: nodeId,
    );
  }

  // ---------------------------------------------------------------------------
  // JSON
  // ---------------------------------------------------------------------------

  /// Converts to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'wallTime': wallTime,
    'logicalCounter': logicalCounter,
    'nodeId': nodeId,
  };

  /// Creates an HLC from a JSON map (e.g. produced by [toJson]).
  factory HybridLogicalClock.fromJson(Map<String, dynamic> json) {
    return HybridLogicalClock(
      wallTime: json['wallTime'] as int,
      logicalCounter: json['logicalCounter'] as int,
      nodeId: json['nodeId'] as String,
    );
  }

  // ---------------------------------------------------------------------------
  // Object overrides
  // ---------------------------------------------------------------------------

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HybridLogicalClock &&
          wallTime == other.wallTime &&
          logicalCounter == other.logicalCounter &&
          nodeId == other.nodeId;

  @override
  int get hashCode => Object.hash(wallTime, logicalCounter, nodeId);

  @override
  String toString() =>
      'HybridLogicalClock(wallTime: $wallTime, logicalCounter: $logicalCounter, nodeId: $nodeId)';
}
