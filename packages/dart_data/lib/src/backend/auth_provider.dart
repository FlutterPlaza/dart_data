import 'dart:async';
import 'backend_adapter.dart';

/// Manages authentication tokens with automatic refresh.
class AuthProvider {
  final BackendAdapter _adapter;
  AuthToken? _token;
  final _controller = StreamController<AuthToken?>.broadcast();

  AuthProvider(this._adapter);

  /// Current token (may be null if not authenticated).
  AuthToken? get token => _token;

  /// Stream of token changes.
  Stream<AuthToken?> get tokenStream => _controller.stream;

  /// Whether the user is currently authenticated.
  bool get isAuthenticated => _token != null && !_token!.isExpired;

  /// Authenticate with credentials.
  Future<AuthToken> authenticate(AuthCredentials credentials) async {
    _token = await _adapter.authenticate(credentials);
    _controller.add(_token);
    return _token!;
  }

  /// Get a valid token, refreshing if needed.
  Future<AuthToken?> getValidToken() async {
    if (_token == null) return null;
    if (_token!.isExpired) {
      _token = await _adapter.refreshToken(_token!);
      _controller.add(_token);
    }
    return _token;
  }

  /// Clear the current token (logout).
  void clearToken() {
    _token = null;
    _controller.add(null);
  }

  void dispose() {
    _controller.close();
  }
}
