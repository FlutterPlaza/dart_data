import '../../model/annotations.dart';
import '../conflict_resolver.dart';

/// Resolves conflicts by comparing HLC timestamps.
///
/// The version with the higher HLC wins. When HLC timestamps are equal
/// (same wallTime and logicalCounter), the nodeId is compared
/// lexicographically for a deterministic tiebreak.
class LastWriteWinsResolver implements ConflictResolver {
  const LastWriteWinsResolver();

  @override
  Future<ConflictResult> resolve(ConflictContext context) async {
    final localHlc = context.localOperation.hlc;
    final serverHlc = context.serverHlc;

    // If server HLC is not available, client wins by default.
    if (serverHlc == null) {
      return ConflictResult.resolved(
        data: context.localOperation.payload,
        strategy: ConflictStrategy.lastWriteWins,
        description: 'Client wins (no server HLC available)',
      );
    }

    final comparison = localHlc.compareTo(serverHlc);

    if (comparison > 0) {
      // Local is newer.
      return ConflictResult.resolved(
        data: context.localOperation.payload,
        strategy: ConflictStrategy.lastWriteWins,
        description: 'Client version wins (newer HLC)',
      );
    } else if (comparison < 0) {
      // Server is newer.
      return ConflictResult.resolved(
        data: context.serverData,
        strategy: ConflictStrategy.lastWriteWins,
        description: 'Server version wins (newer HLC)',
      );
    } else {
      // HLCs are exactly equal (same wallTime, logicalCounter, nodeId).
      // This is extremely unlikely in practice. Fall back to server wins.
      return ConflictResult.resolved(
        data: context.serverData,
        strategy: ConflictStrategy.lastWriteWins,
        description: 'Server version wins (identical HLC tiebreak)',
      );
    }
  }
}
