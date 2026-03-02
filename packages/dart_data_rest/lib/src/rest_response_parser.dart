import 'dart:convert';

import 'package:dart_data/dart_data.dart';
import 'package:http/http.dart' as http;

/// Parses HTTP responses into dart_data result types.
class RestResponseParser {
  /// Parse a push response into a [PushResult].
  PushResult parsePushResponse(http.Response response, String operationId) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return PushResult(operationId: operationId, status: PushStatus.accepted);
    }

    if (response.statusCode == 409) {
      Map<String, dynamic>? serverVersion;
      try {
        serverVersion = jsonDecode(response.body) as Map<String, dynamic>?;
      } catch (_) {}
      return PushResult(
        operationId: operationId,
        status: PushStatus.conflicted,
        serverVersion: serverVersion,
        errorMessage: 'Conflict: ${response.statusCode}',
      );
    }

    if (response.statusCode == 429) {
      final retryAfterHeader = response.headers['retry-after'];
      final retryAfterSeconds = retryAfterHeader != null
          ? int.tryParse(retryAfterHeader)
          : null;
      return PushResult(
        operationId: operationId,
        status: PushStatus.rejected,
        errorMessage: 'Rate limited: ${response.statusCode}',
        retryAfter: retryAfterSeconds != null
            ? Duration(seconds: retryAfterSeconds)
            : const Duration(seconds: 60),
      );
    }

    return PushResult(
      operationId: operationId,
      status: PushStatus.rejected,
      errorMessage: 'HTTP ${response.statusCode}: ${response.body}',
    );
  }

  /// Parse a pull response into a [PullResult].
  PullResult parsePullResponse(http.Response response, String modelType) {
    if (response.statusCode != 200) {
      throw RestException(
        statusCode: response.statusCode,
        message: 'Pull failed: HTTP ${response.statusCode}',
        body: response.body,
      );
    }

    final body = jsonDecode(response.body);
    final List<dynamic> items;
    final bool hasMore;
    final String? serverTimestampStr;

    if (body is Map<String, dynamic>) {
      items = (body['data'] ?? body['items'] ?? <dynamic>[]) as List<dynamic>;
      hasMore = (body['has_more'] ?? body['hasMore'] ?? false) as bool;
      serverTimestampStr =
          (body['server_timestamp'] ?? body['serverTimestamp']) as String?;
    } else if (body is List) {
      items = body;
      hasMore = false;
      serverTimestampStr = null;
    } else {
      items = [];
      hasMore = false;
      serverTimestampStr = null;
    }

    final serverTimestamp = serverTimestampStr != null
        ? DateTime.parse(serverTimestampStr)
        : DateTime.now().toUtc();

    final changes = items.map((item) {
      final map = item as Map<String, dynamic>;
      final recordId = (map['id'] ?? '').toString();
      final isDeleted = map['deleted'] == true || map['_deleted'] == true;

      return RemoteChange(
        modelType: modelType,
        recordId: recordId,
        type: isDeleted ? OperationType.delete : OperationType.update,
        data: map,
        serverTimestamp: serverTimestamp,
      );
    }).toList();

    return PullResult(
      changes: changes,
      serverTimestamp: serverTimestamp,
      hasMore: hasMore,
    );
  }
}

/// Exception thrown by REST operations.
class RestException implements Exception {
  final int statusCode;
  final String message;
  final String? body;

  const RestException({
    required this.statusCode,
    required this.message,
    this.body,
  });

  @override
  String toString() => 'RestException($statusCode): $message';
}
