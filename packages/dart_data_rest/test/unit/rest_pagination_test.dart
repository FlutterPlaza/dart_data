import 'package:dart_data_rest/src/rest_pagination.dart';
import 'package:test/test.dart';

void main() {
  group('OffsetLimitPagination', () {
    test('generates offset and limit params', () {
      const pagination = OffsetLimitPagination();
      final params = pagination.queryParams(2, 10);
      expect(params['offset'], '20');
      expect(params['limit'], '10');
    });

    test('uses custom param names', () {
      const pagination = OffsetLimitPagination(
        offsetParam: 'skip',
        limitParam: 'take',
      );
      final params = pagination.queryParams(1, 25);
      expect(params['skip'], '25');
      expect(params['take'], '25');
    });
  });

  group('CursorPagination', () {
    test('generates limit param without cursor initially', () {
      final pagination = CursorPagination();
      final params = pagination.queryParams(0, 10);
      expect(params.containsKey('cursor'), isFalse);
      expect(params['limit'], '10');
    });

    test('includes cursor when set', () {
      final pagination = CursorPagination();
      pagination.cursor = 'abc123';
      final params = pagination.queryParams(1, 10);
      expect(params['cursor'], 'abc123');
      expect(params['limit'], '10');
    });
  });
}
