import 'dart:async';
import '../sync/sync_operation.dart';

/// Configuration for a backend adapter.
class BackendConfig {
  final String? url;
  final Map<String, String> headers;
  final Duration timeout;

  const BackendConfig({
    this.url,
    this.headers = const {},
    this.timeout = const Duration(seconds: 30),
  });
}

/// Result of pushing a single operation to the backend.
class PushResult {
  final String operationId;
  final PushStatus status;
  final Map<String, dynamic>?
  serverVersion; // if conflicted, the server's version
  final String? errorMessage;
  final Duration? retryAfter; // for rate limiting

  const PushResult({
    required this.operationId,
    required this.status,
    this.serverVersion,
    this.errorMessage,
    this.retryAfter,
  });
}

/// Status of a push attempt.
enum PushStatus {
  accepted, // Server accepted the change
  rejected, // Server rejected (e.g., validation error)
  conflicted, // Conflict with server version
}

/// Result of pulling changes from the backend.
class PullResult {
  final List<RemoteChange> changes;
  final DateTime serverTimestamp; // Use as "since" for next pull
  final bool hasMore; // For pagination

  const PullResult({
    required this.changes,
    required this.serverTimestamp,
    this.hasMore = false,
  });
}

/// A single change received from the remote backend.
class RemoteChange {
  final String modelType;
  final String recordId;
  final OperationType type; // create, update, delete
  final Map<String, dynamic> data;
  final DateTime serverTimestamp;
  final Set<String> changedFields;

  const RemoteChange({
    required this.modelType,
    required this.recordId,
    required this.type,
    required this.data,
    required this.serverTimestamp,
    this.changedFields = const {},
  });
}

/// Authentication token.
class AuthToken {
  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;

  const AuthToken({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
  });

  bool get isExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);
}

/// Authentication credentials (generic).
class AuthCredentials {
  final Map<String, dynamic> data;
  const AuthCredentials(this.data);
}

/// Abstract backend adapter interface.
/// Implementations connect to specific backends (Supabase, Firebase, REST, etc.).
abstract class BackendAdapter {
  /// Initialize the connection (auth, setup, etc.).
  Future<void> initialize(BackendConfig config);

  /// Push local changes to the server. Returns results per operation.
  Future<List<PushResult>> push(List<SyncOperation> operations);

  /// Pull remote changes since a timestamp.
  Future<PullResult> pull({
    required String modelType,
    required DateTime since,
    int? limit,
  });

  /// Subscribe to real-time changes (optional).
  /// Returns null if the backend doesn't support real-time.
  Stream<RemoteChange>? subscribe(String modelType);

  /// Authenticate and return a token.
  Future<AuthToken> authenticate(AuthCredentials credentials);

  /// Refresh an expired token.
  Future<AuthToken> refreshToken(AuthToken token);

  /// Dispose resources.
  Future<void> dispose();
}
