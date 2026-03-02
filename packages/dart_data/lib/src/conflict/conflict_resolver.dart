import '../model/annotations.dart';
import '../sync/clock.dart';
import '../sync/sync_operation.dart';

/// The outcome of a conflict resolution attempt.
enum ConflictOutcome {
  /// The conflict was resolved; use [ConflictResult.resolvedData].
  resolved,

  /// The conflict could not be resolved automatically.
  unresolved,
}

/// All the information a resolver needs to make a decision.
///
/// Resolvers are pure: they receive a [ConflictContext] and return a
/// [ConflictResult] without side effects.
class ConflictContext {
  /// The local (client) operation that conflicted.
  final SyncOperation localOperation;

  /// The server's version of the record (from [PushResult.serverVersion]).
  final Map<String, dynamic> serverData;

  /// The common ancestor version, if available.
  ///
  /// For three-way merge this is the last-known-good state (the version
  /// that was accepted by both sides). `null` when no base version is
  /// tracked yet (e.g. first sync).
  final Map<String, dynamic>? baseData;

  /// The HLC timestamp of the server version, if available.
  final HybridLogicalClock? serverHlc;

  /// Per-field conflict strategy overrides (from [SyncField] annotations).
  final Map<String, ConflictStrategy> fieldStrategies;

  /// The model type (e.g. 'Todo').
  final String modelType;

  /// The record ID.
  final String recordId;

  const ConflictContext({
    required this.localOperation,
    required this.serverData,
    this.baseData,
    this.serverHlc,
    this.fieldStrategies = const {},
    required this.modelType,
    required this.recordId,
  });
}

/// The result of a conflict resolution attempt.
class ConflictResult {
  /// Whether the conflict was resolved or not.
  final ConflictOutcome outcome;

  /// The merged/resolved data to use. Only meaningful when
  /// [outcome] is [ConflictOutcome.resolved].
  final Map<String, dynamic>? resolvedData;

  /// Human-readable description of what the resolver decided.
  final String? description;

  /// The strategy that was used to resolve the conflict.
  final ConflictStrategy strategy;

  const ConflictResult({
    required this.outcome,
    this.resolvedData,
    this.description,
    required this.strategy,
  });

  /// Convenience constructor for a resolved conflict.
  const ConflictResult.resolved({
    required Map<String, dynamic> data,
    required this.strategy,
    this.description,
  }) : outcome = ConflictOutcome.resolved,
       resolvedData = data;

  /// Convenience constructor for an unresolved conflict.
  const ConflictResult.unresolved({required this.strategy, this.description})
    : outcome = ConflictOutcome.unresolved,
      resolvedData = null;
}

/// Abstract interface for conflict resolution strategies.
///
/// Implementations must be pure: given a [ConflictContext], return a
/// [ConflictResult]. No side effects, no logging — the [SyncEngine]
/// coordinates logging via [ConflictLog].
abstract class ConflictResolver {
  /// Resolve a conflict described by [context].
  ///
  /// Implementations may be synchronous or asynchronous (e.g. the manual
  /// resolver awaits user input).
  Future<ConflictResult> resolve(ConflictContext context);
}

/// Factory that maps [ConflictStrategy] enum values to [ConflictResolver]
/// instances.
///
/// Built-in strategies (LWW, serverWins, clientWins, fieldLevelMerge,
/// threeWayMerge) are auto-registered. The [manual] strategy must be
/// explicitly registered because it requires a user-provided callback.
class ConflictResolverFactory {
  final Map<ConflictStrategy, ConflictResolver> _resolvers = {};

  /// Register a resolver for a given strategy.
  void register(ConflictStrategy strategy, ConflictResolver resolver) {
    _resolvers[strategy] = resolver;
  }

  /// Get the resolver for a given strategy.
  ///
  /// Throws [StateError] if no resolver is registered for the strategy.
  ConflictResolver getResolver(ConflictStrategy strategy) {
    final resolver = _resolvers[strategy];
    if (resolver == null) {
      throw StateError(
        'No resolver registered for strategy: $strategy. '
        'Call register() first.',
      );
    }
    return resolver;
  }

  /// Whether a resolver is registered for the given strategy.
  bool hasResolver(ConflictStrategy strategy) {
    return _resolvers.containsKey(strategy);
  }

  /// All registered strategies.
  Set<ConflictStrategy> get registeredStrategies =>
      Set.unmodifiable(_resolvers.keys);
}
