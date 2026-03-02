import 'dart:async';

import '../../model/annotations.dart';
import '../conflict_resolver.dart';
import 'last_write_wins.dart';

/// Callback type for manual conflict resolution.
///
/// Receives the [ConflictContext] and must return a [ConflictResult] or
/// `null` (which signals that the conflict should remain unresolved).
typedef ManualResolveCallback =
    Future<ConflictResult?> Function(ConflictContext context);

/// Resolves conflicts by delegating to a user-provided callback.
///
/// If the callback times out, falls back to LWW. If the callback returns
/// `null`, the conflict is marked as unresolved.
class ManualResolver implements ConflictResolver {
  final ManualResolveCallback _callback;
  final Duration _timeout;

  /// Creates a [ManualResolver].
  ///
  /// [callback] is invoked with the conflict context. It must return a
  /// [ConflictResult] or `null`.
  ///
  /// [timeout] is the maximum time to wait for the callback. Defaults to
  /// 30 seconds. On timeout, the resolver falls back to LWW.
  const ManualResolver({
    required ManualResolveCallback callback,
    Duration timeout = const Duration(seconds: 30),
  }) : _callback = callback,
       _timeout = timeout;

  @override
  Future<ConflictResult> resolve(ConflictContext context) async {
    try {
      final result = await _callback(context).timeout(_timeout);

      if (result == null) {
        // User chose not to resolve.
        return const ConflictResult.unresolved(
          strategy: ConflictStrategy.manual,
          description: 'Manual resolution returned null (unresolved)',
        );
      }

      return result;
    } on TimeoutException {
      // Timeout: fall back to LWW.
      final lwwResult = await const LastWriteWinsResolver().resolve(context);
      return ConflictResult.resolved(
        data: lwwResult.resolvedData!,
        strategy: ConflictStrategy.manual,
        description:
            'Manual resolution timed out, fell back to LWW: '
            '${lwwResult.description}',
      );
    }
  }
}
