import 'package:dart_data_generator/src/type_mapper.dart';
import 'package:test/test.dart';

void main() {
  group('TypeMapper', () {
    group('getSqliteTypeName', () {
      test('maps String to SqliteType.text', () {
        expect(TypeMapper.getSqliteTypeName('String'), 'SqliteType.text');
      });

      test('maps int to SqliteType.integer', () {
        expect(TypeMapper.getSqliteTypeName('int'), 'SqliteType.integer');
      });

      test('maps double to SqliteType.real', () {
        expect(TypeMapper.getSqliteTypeName('double'), 'SqliteType.real');
      });

      test('maps bool to SqliteType.integer', () {
        expect(TypeMapper.getSqliteTypeName('bool'), 'SqliteType.integer');
      });

      test('maps DateTime to SqliteType.integer', () {
        expect(TypeMapper.getSqliteTypeName('DateTime'), 'SqliteType.integer');
      });

      test('maps unknown type to SqliteType.text as fallback', () {
        expect(TypeMapper.getSqliteTypeName('CustomClass'), 'SqliteType.text');
      });

      test('handles nullable String type', () {
        expect(TypeMapper.getSqliteTypeName('String?'), 'SqliteType.text');
      });

      test('handles nullable int type', () {
        expect(TypeMapper.getSqliteTypeName('int?'), 'SqliteType.integer');
      });

      test('handles nullable DateTime type', () {
        expect(TypeMapper.getSqliteTypeName('DateTime?'), 'SqliteType.integer');
      });
    });

    group('toSnakeCase', () {
      test('converts camelCase to snake_case', () {
        expect(TypeMapper.toSnakeCase('dueDate'), 'due_date');
      });

      test('leaves simple lowercase name unchanged', () {
        expect(TypeMapper.toSnakeCase('simple'), 'simple');
      });

      test('converts createdAt to created_at', () {
        expect(TypeMapper.toSnakeCase('createdAt'), 'created_at');
      });

      test('converts multiple uppercase letters', () {
        expect(TypeMapper.toSnakeCase('myHTTPUrl'), 'my_h_t_t_p_url');
      });

      test('converts single uppercase at start', () {
        expect(TypeMapper.toSnakeCase('Todo'), '_todo');
      });

      test('converts lastSyncedAt correctly', () {
        expect(TypeMapper.toSnakeCase('lastSyncedAt'), 'last_synced_at');
      });
    });

    group('classNameToTableName', () {
      test('converts PascalCase class name to table name', () {
        expect(TypeMapper.classNameToTableName('Todo'), 'todo');
      });

      test('converts multi-word PascalCase class name', () {
        expect(TypeMapper.classNameToTableName('TodoItem'), 'todo_item');
      });

      test('converts single lowercase name', () {
        expect(TypeMapper.classNameToTableName('user'), 'user');
      });

      test('converts uppercase acronym class name', () {
        expect(
          TypeMapper.classNameToTableName('HTTPRequest'),
          'h_t_t_p_request',
        );
      });
    });

    group('fromJsonExpression', () {
      test('generates String deserialization', () {
        expect(
          TypeMapper.fromJsonExpression("json['name']", 'String', false),
          "json['name'] as String",
        );
      });

      test('generates nullable String deserialization', () {
        expect(
          TypeMapper.fromJsonExpression("json['name']", 'String?', false),
          "json['name'] as String?",
        );
      });

      test('generates String deserialization with nullable flag', () {
        expect(
          TypeMapper.fromJsonExpression("json['name']", 'String', true),
          "json['name'] as String?",
        );
      });

      test('generates int deserialization', () {
        expect(
          TypeMapper.fromJsonExpression("json['count']", 'int', false),
          "json['count'] as int",
        );
      });

      test('generates nullable int deserialization', () {
        expect(
          TypeMapper.fromJsonExpression("json['count']", 'int?', false),
          "json['count'] as int?",
        );
      });

      test('generates double deserialization', () {
        expect(
          TypeMapper.fromJsonExpression("json['price']", 'double', false),
          "(json['price'] as num).toDouble()",
        );
      });

      test('generates nullable double deserialization', () {
        expect(
          TypeMapper.fromJsonExpression("json['price']", 'double?', false),
          "(json['price'] as num?)?.toDouble()",
        );
      });

      test('generates bool deserialization from int', () {
        expect(
          TypeMapper.fromJsonExpression("json['active']", 'bool', false),
          "(json['active'] as int) != 0",
        );
      });

      test('generates nullable bool deserialization', () {
        expect(
          TypeMapper.fromJsonExpression("json['active']", 'bool?', false),
          "json['active'] != null ? (json['active'] as int) != 0 : null",
        );
      });

      test('generates DateTime deserialization from epoch', () {
        expect(
          TypeMapper.fromJsonExpression("json['created']", 'DateTime', false),
          "DateTime.fromMillisecondsSinceEpoch(json['created'] as int, "
          'isUtc: true)',
        );
      });

      test('generates nullable DateTime deserialization', () {
        expect(
          TypeMapper.fromJsonExpression("json['created']", 'DateTime?', false),
          "json['created'] != null "
          "? DateTime.fromMillisecondsSinceEpoch(json['created'] as int, "
          'isUtc: true) '
          ': null',
        );
      });

      test('passes through unknown types', () {
        expect(
          TypeMapper.fromJsonExpression("json['custom']", 'CustomType', false),
          "json['custom']",
        );
      });
    });

    group('toJsonExpression', () {
      test('passes through String field', () {
        expect(
          TypeMapper.toJsonExpression('model.name', 'String', false),
          'model.name',
        );
      });

      test('passes through int field', () {
        expect(
          TypeMapper.toJsonExpression('model.count', 'int', false),
          'model.count',
        );
      });

      test('passes through double field', () {
        expect(
          TypeMapper.toJsonExpression('model.price', 'double', false),
          'model.price',
        );
      });

      test('converts bool to int (0/1)', () {
        expect(
          TypeMapper.toJsonExpression('model.active', 'bool', false),
          'model.active ? 1 : 0',
        );
      });

      test('converts nullable bool to int with null check', () {
        expect(
          TypeMapper.toJsonExpression('model.active', 'bool?', false),
          'model.active != null ? (model.active! ? 1 : 0) : null',
        );
      });

      test('converts bool to int when nullable flag is set', () {
        expect(
          TypeMapper.toJsonExpression('model.active', 'bool', true),
          'model.active != null ? (model.active! ? 1 : 0) : null',
        );
      });

      test('converts DateTime to epoch millis', () {
        expect(
          TypeMapper.toJsonExpression('model.created', 'DateTime', false),
          'model.created.toUtc().millisecondsSinceEpoch',
        );
      });

      test('converts nullable DateTime to epoch millis', () {
        expect(
          TypeMapper.toJsonExpression('model.created', 'DateTime?', false),
          'model.created?.toUtc().millisecondsSinceEpoch',
        );
      });

      test('passes through unknown types', () {
        expect(
          TypeMapper.toJsonExpression('model.custom', 'CustomType', false),
          'model.custom',
        );
      });
    });

    group('stripNullability', () {
      test('removes trailing ? from nullable type', () {
        expect(TypeMapper.stripNullability('String?'), 'String');
      });

      test('leaves non-nullable type unchanged', () {
        expect(TypeMapper.stripNullability('String'), 'String');
      });

      test('handles DateTime?', () {
        expect(TypeMapper.stripNullability('DateTime?'), 'DateTime');
      });

      test('handles int', () {
        expect(TypeMapper.stripNullability('int'), 'int');
      });
    });

    group('defaultValueForType', () {
      test('returns empty string for String', () {
        expect(TypeMapper.defaultValueForType('String'), "''");
      });

      test('returns 0 for int', () {
        expect(TypeMapper.defaultValueForType('int'), '0');
      });

      test('returns 0.0 for double', () {
        expect(TypeMapper.defaultValueForType('double'), '0.0');
      });

      test('returns false for bool', () {
        expect(TypeMapper.defaultValueForType('bool'), 'false');
      });

      test('returns epoch DateTime for DateTime', () {
        expect(
          TypeMapper.defaultValueForType('DateTime'),
          'DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)',
        );
      });

      test('returns null for nullable types', () {
        expect(TypeMapper.defaultValueForType('String?'), 'null');
        expect(TypeMapper.defaultValueForType('int?'), 'null');
        expect(TypeMapper.defaultValueForType('DateTime?'), 'null');
      });

      test('returns empty string for unknown types', () {
        expect(TypeMapper.defaultValueForType('CustomType'), "''");
      });
    });
  });
}
