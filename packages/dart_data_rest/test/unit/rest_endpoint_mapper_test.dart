import 'package:dart_data_rest/dart_data_rest.dart';
import 'package:test/test.dart';

void main() {
  group('RestEndpointMapper', () {
    test('uses configured endpoint path', () {
      final config = const RestConfig(
        baseUrl: 'https://api.example.com',
        endpoints: {'Todo': RestEndpointConfig(path: '/v2/tasks')},
      );
      final mapper = RestEndpointMapper(config);

      final uri = mapper.collectionUri('Todo');
      expect(uri.toString(), 'https://api.example.com/v2/tasks');
    });

    test('generates default path for unconfigured model', () {
      final config = const RestConfig(baseUrl: 'https://api.example.com');
      final mapper = RestEndpointMapper(config);

      final uri = mapper.collectionUri('User');
      expect(uri.path, '/api/users');
    });

    test('appends query parameters to collection URI', () {
      final config = const RestConfig(
        baseUrl: 'https://api.example.com',
        endpoints: {'Todo': RestEndpointConfig(path: '/api/todos')},
      );
      final mapper = RestEndpointMapper(config);

      final uri = mapper.collectionUri('Todo', queryParams: {'limit': '10'});
      expect(uri.queryParameters['limit'], '10');
    });

    test('builds resource URI with record ID', () {
      final config = const RestConfig(
        baseUrl: 'https://api.example.com',
        endpoints: {'Todo': RestEndpointConfig(path: '/api/todos')},
      );
      final mapper = RestEndpointMapper(config);

      final uri = mapper.resourceUri('Todo', 'abc-123');
      expect(uri.toString(), 'https://api.example.com/api/todos/abc-123');
    });

    test('handles model names already ending in s', () {
      final config = const RestConfig(baseUrl: 'https://api.example.com');
      final mapper = RestEndpointMapper(config);

      final uri = mapper.collectionUri('Status');
      expect(uri.path, '/api/status');
    });
  });
}
