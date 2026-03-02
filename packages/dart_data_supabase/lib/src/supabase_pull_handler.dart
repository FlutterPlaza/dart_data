import 'package:dart_data/dart_data.dart';

import 'package:supabase/supabase.dart';

import 'supabase_config.dart';

/// Handles pull operations (querying changes) from Supabase.
class SupabasePullHandler {
  final SupabaseClient _client;
  final SupabaseConfig _config;

  SupabasePullHandler({
    required SupabaseClient client,
    required SupabaseConfig config,
  }) : _client = client,
       _config = config;

  /// Pull changes from a table since the given timestamp.
  Future<PullResult> pull({
    required String modelType,
    required DateTime since,
    int? limit,
  }) async {
    final table = _config.tableFor(modelType);

    var query = _client
        .from(table)
        .select()
        .gt(_config.modifiedAtColumn, since.toUtc().toIso8601String())
        .order(_config.modifiedAtColumn, ascending: true);

    if (limit != null) {
      query = query.limit(limit);
    }

    final List<dynamic> rows = await query;

    final now = DateTime.now().toUtc();
    final changes = rows.map((row) {
      final map = row as Map<String, dynamic>;
      final recordId = (map[_config.primaryKeyColumn] ?? '').toString();
      final isDeleted = map['deleted'] == true || map['_deleted'] == true;

      return RemoteChange(
        modelType: modelType,
        recordId: recordId,
        type: isDeleted ? OperationType.delete : OperationType.update,
        data: map,
        serverTimestamp: now,
      );
    }).toList();

    return PullResult(
      changes: changes,
      serverTimestamp: now,
      hasMore: limit != null && rows.length == limit,
    );
  }
}
