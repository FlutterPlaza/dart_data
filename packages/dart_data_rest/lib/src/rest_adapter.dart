import 'dart:convert';

import 'package:dart_data/dart_data.dart';
import 'package:http/http.dart' as http;

import 'rest_config.dart';
import 'rest_endpoint_mapper.dart';
import 'rest_response_parser.dart' show RestResponseParser, RestException;

/// REST backend adapter for dart_data.
///
/// Maps CRUD operations to standard HTTP methods:
/// - Create → POST
/// - Update → PATCH
/// - Delete → DELETE
/// - Pull → GET
class RestAdapter implements BackendAdapter {
  final http.Client _client;
  final RestResponseParser _parser;

  RestConfig? _config;
  RestEndpointMapper? _mapper;
  AuthToken? _authToken;

  /// Creates a [RestAdapter].
  ///
  /// Pass a custom [client] for testing (e.g., `MockClient`).
  /// Pass a custom [parser] to override response parsing.
  RestAdapter({http.Client? client, RestResponseParser? parser})
    : _client = client ?? http.Client(),
      _parser = parser ?? RestResponseParser();

  /// The current endpoint mapper (available after [initialize]).
  RestEndpointMapper? get mapper => _mapper;

  @override
  Future<void> initialize(BackendConfig config) async {
    if (config is! RestConfig) {
      throw ArgumentError('RestAdapter requires a RestConfig');
    }
    _config = config;
    _mapper = RestEndpointMapper(config);
  }

  @override
  Future<List<PushResult>> push(List<SyncOperation> operations) async {
    _ensureInitialized();
    final results = <PushResult>[];

    for (final op in operations) {
      try {
        final result = await _pushOne(op);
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
    final config = _config!;

    final queryParams = <String, String>{
      config.modifiedAfterParam: since.toUtc().toIso8601String(),
    };
    if (limit != null) {
      queryParams[config.limitParam] = '$limit';
    }

    final uri = _mapper!.collectionUri(modelType, queryParams: queryParams);
    final response = await _client.get(uri, headers: _buildHeaders());

    return _parser.parsePullResponse(response, modelType);
  }

  @override
  Stream<RemoteChange>? subscribe(String modelType) => null;

  @override
  Future<AuthToken> authenticate(AuthCredentials credentials) async {
    _ensureInitialized();
    final uri = Uri.parse('${_config!.baseUrl}/auth/token');
    final response = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', ..._config!.headers},
      body: jsonEncode(credentials.data),
    );

    if (response.statusCode != 200) {
      throw RestException(
        statusCode: response.statusCode,
        message: 'Authentication failed',
        body: response.body,
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    _authToken = AuthToken(
      accessToken: body['access_token'] as String,
      refreshToken: body['refresh_token'] as String?,
      expiresAt: body['expires_at'] != null
          ? DateTime.parse(body['expires_at'] as String)
          : null,
    );
    return _authToken!;
  }

  @override
  Future<AuthToken> refreshToken(AuthToken token) async {
    _ensureInitialized();
    final uri = Uri.parse('${_config!.baseUrl}/auth/refresh');
    final response = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', ..._config!.headers},
      body: jsonEncode({'refresh_token': token.refreshToken}),
    );

    if (response.statusCode != 200) {
      throw RestException(
        statusCode: response.statusCode,
        message: 'Token refresh failed',
        body: response.body,
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    _authToken = AuthToken(
      accessToken: body['access_token'] as String,
      refreshToken: body['refresh_token'] as String?,
      expiresAt: body['expires_at'] != null
          ? DateTime.parse(body['expires_at'] as String)
          : null,
    );
    return _authToken!;
  }

  @override
  Future<void> dispose() async {
    _client.close();
  }

  // ---------------------------------------------------------------------------
  // Private
  // ---------------------------------------------------------------------------

  Future<PushResult> _pushOne(SyncOperation op) async {
    final mapper = _mapper!;
    final http.Response response;

    switch (op.type) {
      case OperationType.create:
        final uri = mapper.collectionUri(op.modelType);
        final method =
            mapper.endpointConfig(op.modelType).createMethod ?? 'POST';
        response = await _send(method, uri, body: op.payload);
        break;
      case OperationType.update:
        final uri = mapper.resourceUri(op.modelType, op.recordId);
        final method =
            mapper.endpointConfig(op.modelType).updateMethod ?? 'PATCH';
        response = await _send(method, uri, body: op.payload);
        break;
      case OperationType.delete:
        final uri = mapper.resourceUri(op.modelType, op.recordId);
        response = await _send('DELETE', uri);
        break;
    }

    return _parser.parsePushResponse(response, op.id);
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
  }) async {
    final headers = _buildHeaders();
    if (body != null) {
      headers['Content-Type'] = 'application/json';
    }

    switch (method.toUpperCase()) {
      case 'POST':
        return _client.post(
          uri,
          headers: headers,
          body: body != null ? jsonEncode(body) : null,
        );
      case 'PATCH':
        return _client.patch(
          uri,
          headers: headers,
          body: body != null ? jsonEncode(body) : null,
        );
      case 'PUT':
        return _client.put(
          uri,
          headers: headers,
          body: body != null ? jsonEncode(body) : null,
        );
      case 'DELETE':
        return _client.delete(uri, headers: headers);
      default:
        return _client.get(uri, headers: headers);
    }
  }

  Map<String, String> _buildHeaders() {
    final headers = Map<String, String>.from(_config?.headers ?? {});
    if (_authToken != null) {
      headers['Authorization'] = 'Bearer ${_authToken!.accessToken}';
    }
    return headers;
  }

  void _ensureInitialized() {
    if (_config == null || _mapper == null) {
      throw StateError(
        'RestAdapter has not been initialized. '
        'Call initialize() first.',
      );
    }
  }
}
