import '../../model/annotations.dart';
import '../conflict_resolver.dart';

/// Always picks the server version.
class ServerWinsResolver implements ConflictResolver {
  const ServerWinsResolver();

  @override
  Future<ConflictResult> resolve(ConflictContext context) async {
    return ConflictResult.resolved(
      data: context.serverData,
      strategy: ConflictStrategy.serverWins,
      description: 'Server version always wins',
    );
  }
}
