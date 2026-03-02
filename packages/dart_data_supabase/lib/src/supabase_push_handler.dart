import 'package:dart_data/dart_data.dart';
import 'package:supabase/supabase.dart';

import 'supabase_config.dart';

/// Handles push operations (insert/update/delete) against Supabase.
class SupabasePushHandler {
  final SupabaseClient _client;
  final SupabaseConfig _config;

  SupabasePushHandler({
    required SupabaseClient client,
    required SupabaseConfig config,
  }) : _client = client,
       _config = config;

  /// Push a single operation to Supabase.
  Future<PushResult> pushOne(SyncOperation op) async {
    final table = _config.tableFor(op.modelType);

    try {
      switch (op.type) {
        case OperationType.create:
          await _client.from(table).insert(op.payload);
          return PushResult(operationId: op.id, status: PushStatus.accepted);
        case OperationType.update:
          await _client
              .from(table)
              .update(op.payload)
              .eq(_config.primaryKeyColumn, op.recordId);
          return PushResult(operationId: op.id, status: PushStatus.accepted);
        case OperationType.delete:
          await _client
              .from(table)
              .delete()
              .eq(_config.primaryKeyColumn, op.recordId);
          return PushResult(operationId: op.id, status: PushStatus.accepted);
      }
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        // Unique constraint violation → conflict.
        // Fetch the server version for conflict resolution.
        final serverVersion = await _fetchServerVersion(table, op.recordId);
        return PushResult(
          operationId: op.id,
          status: PushStatus.conflicted,
          serverVersion: serverVersion,
          errorMessage: e.message,
        );
      }
      return PushResult(
        operationId: op.id,
        status: PushStatus.rejected,
        errorMessage: '${e.code}: ${e.message}',
      );
    }
  }

  Future<Map<String, dynamic>?> _fetchServerVersion(
    String table,
    String recordId,
  ) async {
    try {
      final result = await _client
          .from(table)
          .select()
          .eq(_config.primaryKeyColumn, recordId)
          .maybeSingle();
      return result;
    } catch (_) {
      return null;
    }
  }
}
