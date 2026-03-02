import 'rest_config.dart';

/// Maps model types to REST endpoint URLs.
class RestEndpointMapper {
  final RestConfig _config;

  RestEndpointMapper(this._config);

  /// Returns the collection URL for a model type (e.g., `/api/todos`).
  Uri collectionUri(String modelType, {Map<String, String>? queryParams}) {
    final path = _pathForModel(modelType);
    return Uri.parse('${_config.baseUrl}$path').replace(
      queryParameters: queryParams != null && queryParams.isNotEmpty
          ? queryParams
          : null,
    );
  }

  /// Returns the single-resource URL (e.g., `/api/todos/123`).
  Uri resourceUri(String modelType, String recordId) {
    final path = _pathForModel(modelType);
    return Uri.parse('${_config.baseUrl}$path/$recordId');
  }

  /// Returns the endpoint config for a model type, or a default one.
  RestEndpointConfig endpointConfig(String modelType) {
    return _config.endpoints[modelType] ??
        RestEndpointConfig(path: '/api/${_pluralize(modelType.toLowerCase())}');
  }

  String _pathForModel(String modelType) {
    return endpointConfig(modelType).path;
  }

  /// Simple pluralization: appends 's' if not already present.
  static String _pluralize(String name) {
    if (name.endsWith('s')) return name;
    return '${name}s';
  }
}
