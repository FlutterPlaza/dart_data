import 'dart:convert';

import 'package:dart_data/dart_data.dart';
import 'package:http/http.dart' as http;

import 'firebase_config.dart';

/// Handles Firebase Authentication via the REST API.
///
/// Uses the Identity Toolkit (identitytoolkit) for sign-in and
/// Secure Token (securetoken) for token refresh.
class FirebaseAuthHandler {
  final http.Client _client;
  final FirebaseConfig _config;

  FirebaseAuthHandler({
    required http.Client client,
    required FirebaseConfig config,
  }) : _client = client,
       _config = config;

  /// Sign in with email/password using the Firebase Auth REST API.
  Future<AuthToken> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    final url = '${_config.authUrl}:signInWithPassword?key=${_config.apiKey}';

    final response = await _client.post(
      Uri.parse(url),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'email': email,
        'password': password,
        'returnSecureToken': true,
      }),
    );

    if (response.statusCode != 200) {
      throw FirebaseAuthException(
        statusCode: response.statusCode,
        message: 'Sign in failed: ${response.body}',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final expiresIn = int.tryParse(body['expiresIn'] as String? ?? '');

    return AuthToken(
      accessToken: body['idToken'] as String,
      refreshToken: body['refreshToken'] as String?,
      expiresAt: expiresIn != null
          ? DateTime.now().toUtc().add(Duration(seconds: expiresIn))
          : null,
    );
  }

  /// Refresh an expired token using the Firebase secure token endpoint.
  Future<AuthToken> refreshToken(AuthToken token) async {
    if (token.refreshToken == null) {
      throw FirebaseAuthException(
        statusCode: 400,
        message: 'No refresh token available',
      );
    }

    final url = '${_config.tokenRefreshUrl}?key=${_config.apiKey}';

    final response = await _client.post(
      Uri.parse(url),
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: 'grant_type=refresh_token&refresh_token=${token.refreshToken}',
    );

    if (response.statusCode != 200) {
      throw FirebaseAuthException(
        statusCode: response.statusCode,
        message: 'Token refresh failed: ${response.body}',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final expiresIn = int.tryParse(body['expires_in'] as String? ?? '');

    return AuthToken(
      accessToken: body['id_token'] as String,
      refreshToken: body['refresh_token'] as String?,
      expiresAt: expiresIn != null
          ? DateTime.now().toUtc().add(Duration(seconds: expiresIn))
          : null,
    );
  }
}

/// Exception thrown by Firebase Auth operations.
class FirebaseAuthException implements Exception {
  final int statusCode;
  final String message;

  const FirebaseAuthException({
    required this.statusCode,
    required this.message,
  });

  @override
  String toString() => 'FirebaseAuthException($statusCode): $message';
}
