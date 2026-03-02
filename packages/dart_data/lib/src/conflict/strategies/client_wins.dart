import '../../model/annotations.dart';
import '../conflict_resolver.dart';

/// Always picks the client (local) version.
class ClientWinsResolver implements ConflictResolver {
  const ClientWinsResolver();

  @override
  Future<ConflictResult> resolve(ConflictContext context) async {
    return ConflictResult.resolved(
      data: context.localOperation.payload,
      strategy: ConflictStrategy.clientWins,
      description: 'Client version always wins',
    );
  }
}
