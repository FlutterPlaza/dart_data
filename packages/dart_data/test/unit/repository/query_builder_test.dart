import 'package:dart_data/src/repository/query.dart';
import 'package:test/test.dart';

void main() {
  group('QueryBuilder', () {
    group('Basic conditions', () {
      test('equals condition', () {
        final qb = QueryBuilder().where('title', equals: 'Buy milk');
        expect(qb.toSql(), 'title = ?');
        expect(qb.args, ['Buy milk']);
      });

      test('not equals condition', () {
        final qb = QueryBuilder().where('status', notEquals: 'done');
        expect(qb.toSql(), 'status != ?');
        expect(qb.args, ['done']);
      });

      test('greater than condition', () {
        final qb = QueryBuilder().where('priority', greaterThan: 5);
        expect(qb.toSql(), 'priority > ?');
        expect(qb.args, [5]);
      });

      test('less than condition', () {
        final qb = QueryBuilder().where('priority', lessThan: 3);
        expect(qb.toSql(), 'priority < ?');
        expect(qb.args, [3]);
      });

      test('greater or equal condition', () {
        final qb = QueryBuilder().where('priority', greaterOrEqual: 5);
        expect(qb.toSql(), 'priority >= ?');
        expect(qb.args, [5]);
      });

      test('less or equal condition', () {
        final qb = QueryBuilder().where('priority', lessOrEqual: 3);
        expect(qb.toSql(), 'priority <= ?');
        expect(qb.args, [3]);
      });

      test('like condition', () {
        final qb = QueryBuilder().where('title', like: '%milk%');
        expect(qb.toSql(), 'title LIKE ?');
        expect(qb.args, ['%milk%']);
      });

      test('IN list condition', () {
        final qb = QueryBuilder().where(
          'status',
          inList: ['open', 'pending', 'review'],
        );
        expect(qb.toSql(), 'status IN (?, ?, ?)');
        expect(qb.args, ['open', 'pending', 'review']);
      });

      test('IS NULL condition', () {
        final qb = QueryBuilder().where('deleted_at', isNull: true);
        expect(qb.toSql(), 'deleted_at IS NULL');
        expect(qb.args, isEmpty);
      });

      test('IS NOT NULL condition', () {
        final qb = QueryBuilder().where('deleted_at', isNull: false);
        expect(qb.toSql(), 'deleted_at IS NOT NULL');
        expect(qb.args, isEmpty);
      });
    });

    group('Compound conditions', () {
      test('AND two conditions', () {
        final qb = QueryBuilder()
            .where('title', equals: 'Buy milk')
            .and()
            .where('completed', equals: 0);
        expect(qb.toSql(), 'title = ? AND completed = ?');
        expect(qb.args, ['Buy milk', 0]);
      });

      test('OR two conditions', () {
        final qb = QueryBuilder()
            .where('priority', equals: 1)
            .or()
            .where('priority', equals: 2);
        expect(qb.toSql(), 'priority = ? OR priority = ?');
        expect(qb.args, [1, 2]);
      });

      test('grouped conditions', () {
        final qb = QueryBuilder().where('status', equals: 'active').and().group(
          (inner) {
            inner
                .where('priority', greaterThan: 5)
                .or()
                .where('title', like: '%urgent%');
          },
        );
        expect(qb.toSql(), 'status = ? AND (priority > ? OR title LIKE ?)');
        expect(qb.args, ['active', 5, '%urgent%']);
      });
    });

    group('Edge cases', () {
      test('empty IN list produces no condition', () {
        final qb = QueryBuilder().where('status', inList: []);
        expect(qb.toSql(), '');
        expect(qb.args, isEmpty);
      });

      test('query args are properly ordered', () {
        final qb = QueryBuilder()
            .where('a', equals: 1)
            .and()
            .where('b', greaterThan: 2)
            .and()
            .where('c', inList: [3, 4, 5]);
        expect(qb.toSql(), 'a = ? AND b > ? AND c IN (?, ?, ?)');
        expect(qb.args, [1, 2, 3, 4, 5]);
      });

      test('args list is unmodifiable', () {
        final qb = QueryBuilder().where('a', equals: 1);
        expect(() => qb.args.add(2), throwsUnsupportedError);
      });
    });
  });

  group('OrderBy', () {
    test('single column ASC', () {
      final order = OrderBy('title');
      expect(order.toSql(), 'title ASC');
    });

    test('single column DESC', () {
      final order = OrderBy('created_at', descending: true);
      expect(order.toSql(), 'created_at DESC');
    });

    test('multiple columns', () {
      final order = OrderBy('priority', descending: true).thenBy('title');
      expect(order.toSql(), 'priority DESC, title ASC');
    });

    test('multiple columns all descending', () {
      final order = OrderBy(
        'priority',
        descending: true,
      ).thenBy('created_at', descending: true);
      expect(order.toSql(), 'priority DESC, created_at DESC');
    });
  });
}
