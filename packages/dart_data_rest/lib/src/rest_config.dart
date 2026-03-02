import 'package:dart_data/dart_data.dart';

/// Configuration for a REST backend adapter.
class RestConfig extends BackendConfig {
  /// Base URL for the REST API (e.g., `https://api.example.com`).
  final String baseUrl;

  /// Per-model endpoint configuration.
  final Map<String, RestEndpointConfig> endpoints;

  /// Default pagination strategy applied when pulling.
  final String modifiedAfterParam;

  /// Query parameter name for limit.
  final String limitParam;

  const RestConfig({
    required this.baseUrl,
    this.endpoints = const {},
    this.modifiedAfterParam = 'modified_after',
    this.limitParam = 'limit',
    super.headers = const {},
    super.timeout = const Duration(seconds: 30),
  }) : super(url: baseUrl);
}

/// Per-model REST endpoint configuration.
class RestEndpointConfig {
  /// The URL path pattern (e.g., `/api/todos`).
  final String path;

  /// Custom HTTP method overrides (defaults: POST=create, PATCH=update, DELETE=delete, GET=pull).
  final String? createMethod;
  final String? updateMethod;

  const RestEndpointConfig({
    required this.path,
    this.createMethod,
    this.updateMethod,
  });
}
