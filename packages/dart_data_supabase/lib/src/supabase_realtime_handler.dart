import 'dart:async';

import 'package:dart_data/dart_data.dart';
import 'package:supabase/supabase.dart';

import 'supabase_config.dart';

/// Handles real-time subscriptions to Supabase Realtime.
///
/// Wraps Supabase Realtime channels and maps postgres change events
/// to [RemoteChange] objects.
class SupabaseRealtimeHandler {
  final SupabaseClient _client;
  final SupabaseConfig _config;
  final Map<String, RealtimeChannel> _channels = {};
  final Map<String, StreamController<RemoteChange>> _controllers = {};

  SupabaseRealtimeHandler({
    required SupabaseClient client,
    required SupabaseConfig config,
  }) : _client = client,
       _config = config;

  /// Subscribe to real-time changes for a model type.
  ///
  /// Returns a broadcast [Stream<RemoteChange>] that emits when
  /// rows are inserted, updated, or deleted in the corresponding table.
  Stream<RemoteChange> subscribe(String modelType) {
    if (_controllers.containsKey(modelType)) {
      return _controllers[modelType]!.stream;
    }

    final controller = StreamController<RemoteChange>.broadcast(
      onCancel: () => _unsubscribe(modelType),
    );
    _controllers[modelType] = controller;

    final table = _config.tableFor(modelType);
    final channelName = 'dart_data_$table';

    final channel = _client.channel(channelName);
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: table,
      callback: (payload) {
        final change = _mapPayloadToChange(modelType, payload);
        if (change != null && !controller.isClosed) {
          controller.add(change);
        }
      },
    );
    channel.subscribe();

    _channels[modelType] = channel;
    return controller.stream;
  }

  /// Unsubscribe from a specific model type.
  Future<void> _unsubscribe(String modelType) async {
    final channel = _channels.remove(modelType);
    if (channel != null) {
      await _client.removeChannel(channel);
    }
    final controller = _controllers.remove(modelType);
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }
  }

  /// Clean up all channels and controllers.
  Future<void> dispose() async {
    for (final modelType in List<String>.from(_channels.keys)) {
      await _unsubscribe(modelType);
    }
  }

  /// Map a Supabase postgres change payload to a [RemoteChange].
  RemoteChange? _mapPayloadToChange(
    String modelType,
    PostgresChangePayload payload,
  ) {
    final OperationType opType;
    final Map<String, dynamic> data;

    switch (payload.eventType) {
      case PostgresChangeEvent.insert:
        opType = OperationType.create;
        data = Map<String, dynamic>.from(payload.newRecord);
        break;
      case PostgresChangeEvent.update:
        opType = OperationType.update;
        data = Map<String, dynamic>.from(payload.newRecord);
        break;
      case PostgresChangeEvent.delete:
        opType = OperationType.delete;
        data = Map<String, dynamic>.from(payload.oldRecord);
        break;
      default:
        return null;
    }

    final recordId = (data[_config.primaryKeyColumn] ?? '').toString();

    // Determine changed fields for updates.
    final changedFields = <String>{};
    if (payload.eventType == PostgresChangeEvent.update) {
      final oldRecord = payload.oldRecord;
      for (final key in data.keys) {
        if (oldRecord[key] != data[key]) {
          changedFields.add(key);
        }
      }
    }

    return RemoteChange(
      modelType: modelType,
      recordId: recordId,
      type: opType,
      data: data,
      serverTimestamp: DateTime.now().toUtc(),
      changedFields: changedFields,
    );
  }
}
