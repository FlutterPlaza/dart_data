import 'dart:convert';

import 'package:uuid/uuid.dart';
import 'clock.dart';

/// The type of mutation that produced this operation.
enum OperationType { create, update, delete }

/// The lifecycle status of a sync operation in the queue.
enum SyncOpStatus {
  pending, // Waiting to be sent
  inFlight, // Currently being sent to the backend
  synced, // Successfully synced
  failed, // Failed, will retry
  conflicted, // Conflict detected, needs resolution
  deadLetter, // Max retries exceeded
}

/// Represents a single local mutation that needs to be synced to the backend.
class SyncOperation {
  final String id;
  final String modelType;
  final String recordId;
  final OperationType type;
  final Map<String, dynamic> payload;
  final Set<String> changedFields;
  final DateTime localTimestamp;
  final HybridLogicalClock hlc;
  final int retryCount;
  final SyncOpStatus status;
  final int sequenceNumber; // For ordering within the queue
  final String? transactionId; // Groups batch operations
  final DateTime? nextRetryAt; // For exponential backoff
  final String? errorMessage; // Last error message

  SyncOperation({
    String? id,
    required this.modelType,
    required this.recordId,
    required this.type,
    required this.payload,
    Set<String>? changedFields,
    DateTime? localTimestamp,
    required this.hlc,
    this.retryCount = 0,
    this.status = SyncOpStatus.pending,
    this.sequenceNumber = 0,
    this.transactionId,
    this.nextRetryAt,
    this.errorMessage,
  }) : id = id ?? const Uuid().v4(),
       changedFields = changedFields ?? {},
       localTimestamp = localTimestamp ?? DateTime.now().toUtc();

  /// Create a copy with modified fields.
  SyncOperation copyWith({
    String? id,
    String? modelType,
    String? recordId,
    OperationType? type,
    Map<String, dynamic>? payload,
    Set<String>? changedFields,
    DateTime? localTimestamp,
    HybridLogicalClock? hlc,
    int? retryCount,
    SyncOpStatus? status,
    int? sequenceNumber,
    String? transactionId,
    DateTime? nextRetryAt,
    String? errorMessage,
  }) {
    return SyncOperation(
      id: id ?? this.id,
      modelType: modelType ?? this.modelType,
      recordId: recordId ?? this.recordId,
      type: type ?? this.type,
      payload: payload ?? this.payload,
      changedFields: changedFields ?? this.changedFields,
      localTimestamp: localTimestamp ?? this.localTimestamp,
      hlc: hlc ?? this.hlc,
      retryCount: retryCount ?? this.retryCount,
      status: status ?? this.status,
      sequenceNumber: sequenceNumber ?? this.sequenceNumber,
      transactionId: transactionId ?? this.transactionId,
      nextRetryAt: nextRetryAt ?? this.nextRetryAt,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }

  /// Serialize to a map for storage.
  Map<String, dynamic> toMap() => {
    'id': id,
    'model_type': modelType,
    'record_id': recordId,
    'type': type.index,
    'payload': jsonEncode(payload),
    'changed_fields': jsonEncode(changedFields.toList()),
    'local_timestamp': localTimestamp.millisecondsSinceEpoch,
    'hlc': hlc.serialize(),
    'retry_count': retryCount,
    'status': status.index,
    'sequence_number': sequenceNumber,
    'transaction_id': transactionId,
    'next_retry_at': nextRetryAt?.millisecondsSinceEpoch,
    'error_message': errorMessage,
  };

  /// Deserialize from a map.
  factory SyncOperation.fromMap(Map<String, dynamic> map) {
    return SyncOperation(
      id: map['id'] as String,
      modelType: map['model_type'] as String,
      recordId: map['record_id'] as String,
      type: OperationType.values[map['type'] as int],
      payload: jsonDecode(map['payload'] as String) as Map<String, dynamic>,
      changedFields: (jsonDecode(map['changed_fields'] as String) as List)
          .cast<String>()
          .toSet(),
      localTimestamp: DateTime.fromMillisecondsSinceEpoch(
        map['local_timestamp'] as int,
        isUtc: true,
      ),
      hlc: HybridLogicalClock.deserialize(map['hlc'] as String),
      retryCount: map['retry_count'] as int,
      status: SyncOpStatus.values[map['status'] as int],
      sequenceNumber: map['sequence_number'] as int,
      transactionId: map['transaction_id'] as String?,
      nextRetryAt: map['next_retry_at'] != null
          ? DateTime.fromMillisecondsSinceEpoch(
              map['next_retry_at'] as int,
              isUtc: true,
            )
          : null,
      errorMessage: map['error_message'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is SyncOperation && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'SyncOperation(id: $id, type: $type, model: $modelType, record: $recordId, status: $status)';
}
