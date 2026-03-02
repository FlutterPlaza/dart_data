import '../../model/annotations.dart';
import '../../sync/clock.dart';
import '../../util/deep_equals.dart';
import '../conflict_resolver.dart';
import 'field_level_merge.dart';

/// Three-way merge resolver.
///
/// Diffs base->local and base->server, then merges non-overlapping changes.
/// For overlapping changes (both sides modified the same field), falls back
/// to LWW.
///
/// Special handling:
/// - **List fields**: set union (deduplicated).
/// - **Map fields**: deep merge (recursive).
///
/// When no base version is available, falls back to [FieldLevelMergeResolver].
class ThreeWayMergeResolver implements ConflictResolver {
  const ThreeWayMergeResolver();

  @override
  Future<ConflictResult> resolve(ConflictContext context) async {
    final baseData = context.baseData;

    // No base version: fall back to field-level merge.
    if (baseData == null) {
      return const FieldLevelMergeResolver().resolve(context);
    }

    final localPayload = context.localOperation.payload;
    final serverData = context.serverData;

    // Compute diffs from base.
    final localDiff = _diff(
      baseData,
      localPayload,
      context.localOperation.changedFields,
    );
    final serverDiff = _diff(baseData, serverData, null);

    // Start with base, apply non-overlapping changes, resolve overlaps.
    final merged = Map<String, dynamic>.from(baseData);

    // Apply all server changes first.
    for (final field in serverDiff.keys) {
      merged[field] = serverDiff[field];
    }

    // Apply local changes, handling overlaps.
    for (final field in localDiff.keys) {
      if (!serverDiff.containsKey(field)) {
        // Only local changed this field.
        merged[field] = localDiff[field];
      } else {
        // Both changed: check for special types.
        final localVal = localDiff[field];
        final serverVal = serverDiff[field];
        final baseVal = baseData[field];

        if (localVal is List && serverVal is List) {
          // Set union for lists.
          merged[field] = _listUnion(baseVal as List?, localVal, serverVal);
        } else if (localVal is Map && serverVal is Map) {
          // Deep merge for maps.
          merged[field] = _deepMerge(
            baseVal as Map<String, dynamic>?,
            Map<String, dynamic>.from(localVal),
            Map<String, dynamic>.from(serverVal),
            context.localOperation.hlc,
            context.serverHlc,
          );
        } else {
          // Scalar overlap: LWW.
          merged[field] = _lww(
            localVal,
            serverVal,
            context.localOperation.hlc,
            context.serverHlc,
          );
        }
      }
    }

    // Handle fields removed by server (present in base, absent in server,
    // not modified by local).
    for (final field in baseData.keys) {
      if (!serverData.containsKey(field) && !localDiff.containsKey(field)) {
        merged.remove(field);
      }
    }

    return ConflictResult.resolved(
      data: merged,
      strategy: ConflictStrategy.threeWayMerge,
      description:
          'Three-way merge: '
          '${localDiff.length} local diff(s), '
          '${serverDiff.length} server diff(s)',
    );
  }

  /// Compute a diff: fields that changed from [base] to [current].
  ///
  /// If [changedFields] is provided, only those fields are considered.
  Map<String, dynamic> _diff(
    Map<String, dynamic> base,
    Map<String, dynamic> current,
    Set<String>? changedFields,
  ) {
    final diff = <String, dynamic>{};

    final fieldsToCheck = changedFields ?? current.keys.toSet();
    for (final key in fieldsToCheck) {
      if (!deepEquals(base[key], current[key])) {
        diff[key] = current[key];
      }
    }

    return diff;
  }

  /// Set union for list values.
  ///
  /// Merges [local] and [server], deduplicating entries. If a [base] is
  /// available, additions from both sides are preserved while removals
  /// from one side are respected only if the other side didn't re-add.
  List<dynamic> _listUnion(
    List<dynamic>? base,
    List<dynamic> local,
    List<dynamic> server,
  ) {
    if (base == null) {
      // No base: simple union.
      final result = List<dynamic>.from(server);
      for (final item in local) {
        if (!result.any((e) => deepEquals(e, item))) {
          result.add(item);
        }
      }
      return result;
    }

    // Three-way list merge:
    // - Items added by local (in local, not in base) → include.
    // - Items added by server (in server, not in base) → include.
    // - Items removed by local (in base, not in local, in server) → remove
    //   unless server re-added.
    // - Items removed by server (in base, in local, not in server) → remove
    //   unless local re-added.
    // - Items in all three → include.
    final result = <dynamic>[];

    // Items in base that survive.
    for (final item in base) {
      final inLocal = local.any((e) => deepEquals(e, item));
      final inServer = server.any((e) => deepEquals(e, item));
      if (inLocal && inServer) {
        result.add(item);
      }
      // If removed by either side, don't include.
    }

    // Items added by local (not in base).
    for (final item in local) {
      final inBase = base.any((e) => deepEquals(e, item));
      if (!inBase && !result.any((e) => deepEquals(e, item))) {
        result.add(item);
      }
    }

    // Items added by server (not in base).
    for (final item in server) {
      final inBase = base.any((e) => deepEquals(e, item));
      if (!inBase && !result.any((e) => deepEquals(e, item))) {
        result.add(item);
      }
    }

    return result;
  }

  /// Deep merge for nested maps.
  Map<String, dynamic> _deepMerge(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> server,
    HybridLogicalClock localHlc,
    HybridLogicalClock? serverHlc,
  ) {
    final allKeys = <String>{...local.keys, ...server.keys};
    if (base != null) allKeys.addAll(base.keys);

    final merged = <String, dynamic>{};

    for (final key in allKeys) {
      final baseVal = base?[key];
      final localVal = local[key];
      final serverVal = server[key];
      final localChanged = !deepEquals(baseVal, localVal);
      final serverChanged = !deepEquals(baseVal, serverVal);

      if (localChanged && !serverChanged) {
        if (local.containsKey(key)) {
          merged[key] = localVal;
        }
        // If local removed it (not containsKey), don't include.
      } else if (serverChanged && !localChanged) {
        if (server.containsKey(key)) {
          merged[key] = serverVal;
        }
      } else if (localChanged && serverChanged) {
        // Both changed: recurse if both maps, otherwise LWW.
        if (localVal is Map && serverVal is Map) {
          merged[key] = _deepMerge(
            baseVal as Map<String, dynamic>?,
            Map<String, dynamic>.from(localVal),
            Map<String, dynamic>.from(serverVal),
            localHlc,
            serverHlc,
          );
        } else {
          merged[key] = _lww(localVal, serverVal, localHlc, serverHlc);
        }
      } else {
        // Neither changed: keep base/current value.
        if (server.containsKey(key)) {
          merged[key] = serverVal;
        } else if (local.containsKey(key)) {
          merged[key] = localVal;
        } else if (base != null && base.containsKey(key)) {
          merged[key] = baseVal;
        }
      }
    }

    return merged;
  }

  /// LWW comparison for scalar values.
  dynamic _lww(
    dynamic localValue,
    dynamic serverValue,
    HybridLogicalClock localHlc,
    HybridLogicalClock? serverHlc,
  ) {
    if (serverHlc == null) return localValue;
    return localHlc > serverHlc ? localValue : serverValue;
  }
}
