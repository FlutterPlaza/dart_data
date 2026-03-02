import '../../model/annotations.dart';
import '../../sync/clock.dart';
import '../../util/deep_equals.dart';
import '../conflict_resolver.dart';

/// Resolves conflicts at the field level.
///
/// For each field in the union of local and server data:
/// - If only the client changed it (not in server data or server matches base),
///   keep the client value.
/// - If only the server changed it (not in local changes), keep the server
///   value.
/// - If both changed the same field:
///   - Check per-field strategy overrides ([ConflictContext.fieldStrategies]).
///   - Fall back to LWW (compare HLC timestamps).
///   - If no HLC is available, server wins.
class FieldLevelMergeResolver implements ConflictResolver {
  const FieldLevelMergeResolver();

  @override
  Future<ConflictResult> resolve(ConflictContext context) async {
    final localPayload = context.localOperation.payload;
    final serverData = context.serverData;
    final localChangedFields = context.localOperation.changedFields;
    final baseData = context.baseData;

    // Start with server data as the base, then overlay local-only changes.
    final merged = Map<String, dynamic>.from(serverData);

    // Determine which fields the server changed (relative to base).
    final serverChangedFields = <String>{};
    if (baseData != null) {
      for (final key in serverData.keys) {
        if (!deepEquals(serverData[key], baseData[key])) {
          serverChangedFields.add(key);
        }
      }
      // Fields removed by server.
      for (final key in baseData.keys) {
        if (!serverData.containsKey(key)) {
          serverChangedFields.add(key);
        }
      }
    } else {
      // No base data: treat all server fields as potentially changed.
      serverChangedFields.addAll(serverData.keys);
    }

    for (final field in localChangedFields) {
      final bothChanged = serverChangedFields.contains(field);

      if (!bothChanged) {
        // Only the client changed this field — keep the client value.
        merged[field] = localPayload[field];
      } else {
        // Both changed the same field — resolve per-field.
        final fieldStrategy = context.fieldStrategies[field];

        if (fieldStrategy == ConflictStrategy.clientWins) {
          merged[field] = localPayload[field];
        } else if (fieldStrategy == ConflictStrategy.serverWins) {
          merged[field] = serverData[field];
        } else {
          // Default: LWW fallback.
          merged[field] = _lwwField(
            localValue: localPayload[field],
            serverValue: serverData[field],
            localHlc: context.localOperation.hlc,
            serverHlc: context.serverHlc,
          );
        }
      }
    }

    return ConflictResult.resolved(
      data: merged,
      strategy: ConflictStrategy.fieldLevelMerge,
      description:
          'Field-level merge: '
          '${localChangedFields.length} local field(s), '
          '${serverChangedFields.length} server field(s)',
    );
  }

  /// LWW comparison for a single field value.
  dynamic _lwwField({
    required dynamic localValue,
    required dynamic serverValue,
    required HybridLogicalClock localHlc,
    HybridLogicalClock? serverHlc,
  }) {
    if (serverHlc == null) return localValue;
    return localHlc > serverHlc ? localValue : serverValue;
  }
}
