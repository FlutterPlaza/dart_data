import 'dart:async';

import 'package:dart_data/dart_data.dart';
import 'package:supabase/supabase.dart';

import 'supabase_auth_handler.dart';
import 'supabase_config.dart';
import 'supabase_pull_handler.dart';
import 'supabase_push_handler.dart';
import 'supabase_realtime_handler.dart';

/// Supabase backend adapter for dart_data.
///
/// Delegates to focused handlers for push, pull, real-time, and auth.
/// Each handler is independently testable.
class SupabaseAdapter implements BackendAdapter {
  SupabaseClient? _client;
  SupabaseConfig? _config;

  SupabasePushHandler? _pushHandler;
  SupabasePullHandler? _pullHandler;
  SupabaseRealtimeHandler? _realtimeHandler;
  SupabaseAuthHandler? _authHandler;

  /// Creates a [SupabaseAdapter].
  ///
  /// For testing, pass custom handlers to override the defaults created
  /// during [initialize].
  SupabaseAdapter({
    SupabasePushHandler? pushHandler,
    SupabasePullHandler? pullHandler,
    SupabaseRealtimeHandler? realtimeHandler,
    SupabaseAuthHandler? authHandler,
  }) : _pushHandler = pushHandler,
       _pullHandler = pullHandler,
       _realtimeHandler = realtimeHandler,
       _authHandler = authHandler;

  @override
  Future<void> initialize(BackendConfig config) async {
    if (config is! SupabaseConfig) {
      throw ArgumentError('SupabaseAdapter requires a SupabaseConfig');
    }
    _config = config;

    _client = SupabaseClient(
      config.supabaseUrl,
      config.supabaseAnonKey,
      headers: config.headers,
    );

    _pushHandler ??= SupabasePushHandler(client: _client!, config: config);
    _pullHandler ??= SupabasePullHandler(client: _client!, config: config);
    _realtimeHandler ??= SupabaseRealtimeHandler(
      client: _client!,
      config: config,
    );
    _authHandler ??= SupabaseAuthHandler(client: _client!);
  }

  @override
  Future<List<PushResult>> push(List<SyncOperation> operations) async {
    _ensureInitialized();
    final results = <PushResult>[];

    for (final op in operations) {
      try {
        final result = await _pushHandler!.pushOne(op);
        results.add(result);
      } catch (e) {
        results.add(
          PushResult(
            operationId: op.id,
            status: PushStatus.rejected,
            errorMessage: e.toString(),
          ),
        );
      }
    }

    return results;
  }

  @override
  Future<PullResult> pull({
    required String modelType,
    required DateTime since,
    int? limit,
  }) async {
    _ensureInitialized();
    return _pullHandler!.pull(modelType: modelType, since: since, limit: limit);
  }

  @override
  Stream<RemoteChange>? subscribe(String modelType) {
    if (_realtimeHandler == null) return null;
    return _realtimeHandler!.subscribe(modelType);
  }

  @override
  Future<AuthToken> authenticate(AuthCredentials credentials) async {
    _ensureInitialized();
    final email = credentials.data['email'] as String?;
    final password = credentials.data['password'] as String?;

    if (email == null || password == null) {
      throw ArgumentError(
        'SupabaseAdapter credentials must contain email and password',
      );
    }

    return _authHandler!.signInWithPassword(email: email, password: password);
  }

  @override
  Future<AuthToken> refreshToken(AuthToken token) async {
    _ensureInitialized();
    return _authHandler!.refreshSession(token.refreshToken);
  }

  @override
  Future<void> dispose() async {
    await _realtimeHandler?.dispose();
    _client?.dispose();
  }

  void _ensureInitialized() {
    if (_config == null) {
      throw StateError(
        'SupabaseAdapter has not been initialized. '
        'Call initialize() first.',
      );
    }
  }
}
