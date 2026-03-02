import 'package:dart_data/dart_data.dart';
import 'package:supabase/supabase.dart';

/// Handles authentication via Supabase GoTrue.
class SupabaseAuthHandler {
  final SupabaseClient _client;

  SupabaseAuthHandler({required SupabaseClient client}) : _client = client;

  /// Sign in with email/password.
  Future<AuthToken> signInWithPassword({
    required String email,
    required String password,
  }) async {
    final response = await _client.auth.signInWithPassword(
      email: email,
      password: password,
    );

    final session = response.session;
    if (session == null) {
      throw SupabaseAuthException(message: 'No session returned');
    }

    return AuthToken(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken,
      expiresAt: session.expiresAt != null
          ? DateTime.fromMillisecondsSinceEpoch(
              session.expiresAt! * 1000,
              isUtc: true,
            )
          : null,
    );
  }

  /// Refresh the current session.
  Future<AuthToken> refreshSession(String? refreshToken) async {
    final response = await _client.auth.refreshSession();

    final session = response.session;
    if (session == null) {
      throw SupabaseAuthException(message: 'No session after refresh');
    }

    return AuthToken(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken,
      expiresAt: session.expiresAt != null
          ? DateTime.fromMillisecondsSinceEpoch(
              session.expiresAt! * 1000,
              isUtc: true,
            )
          : null,
    );
  }
}

/// Exception thrown by Supabase auth operations.
class SupabaseAuthException implements Exception {
  final String message;

  const SupabaseAuthException({required this.message});

  @override
  String toString() => 'SupabaseAuthException: $message';
}
