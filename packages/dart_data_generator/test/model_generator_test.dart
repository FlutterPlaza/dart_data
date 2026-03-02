import 'package:dart_data_generator/src/model_generator.dart';
import 'package:dart_data_generator/src/type_mapper.dart';
import 'package:test/test.dart';

void main() {
  group('SyncModelGenerator', () {
    group('generateSchema', () {
      test('generates schema class with correct name and table', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'title',
            columnName: 'title',
            dartType: 'String',
            baseType: 'String',
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'Todo',
          'todos',
          fields,
          null,
          'auto',
        );

        expect(result, contains('class TodoSchema extends ModelSchema<Todo>'));
        expect(result, contains("String get modelName => 'Todo'"));
        expect(result, contains("String get tableName => 'todos'"));
      });

      test('generates column definitions for non-ignored fields', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'title',
            columnName: 'title',
            dartType: 'String',
            baseType: 'String',
            isIndexed: true,
          ),
          const FieldInfo(
            dartName: 'isExpanded',
            columnName: 'is_expanded',
            dartType: 'bool',
            baseType: 'bool',
            isIgnored: true,
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'Todo',
          'todos',
          fields,
          null,
          'auto',
        );

        // id column should be present with isPrimaryKey
        expect(result, contains("name: 'id'"));
        expect(result, contains('isPrimaryKey: true'));

        // title column should be present with isIndexed
        expect(result, contains("name: 'title'"));
        expect(result, contains('isIndexed: true'));

        // isExpanded should NOT appear in columns (it is @SyncIgnore)
        expect(result, isNot(contains("name: 'is_expanded'")));
      });

      test('generates index definitions for indexed fields', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'title',
            columnName: 'title',
            dartType: 'String',
            baseType: 'String',
            isIndexed: true,
          ),
          const FieldInfo(
            dartName: 'email',
            columnName: 'email',
            dartType: 'String',
            baseType: 'String',
            isIndexed: true,
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'User',
          'users',
          fields,
          null,
          'auto',
        );

        expect(result, contains("name: 'idx_users_title'"));
        expect(result, contains("columns: ['title']"));
        expect(result, contains("name: 'idx_users_email'"));
        expect(result, contains("columns: ['email']"));
      });

      test('generates fromJson with type conversions', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'completed',
            columnName: 'completed',
            dartType: 'bool',
            baseType: 'bool',
          ),
          const FieldInfo(
            dartName: 'dueDate',
            columnName: 'due_date',
            dartType: 'DateTime?',
            baseType: 'DateTime',
            isNullable: true,
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'Todo',
          'todos',
          fields,
          null,
          'auto',
        );

        // fromJson should have bool conversion
        expect(result, contains("(json['completed'] as int) != 0"));

        // fromJson should have nullable DateTime conversion
        expect(result, contains("json['due_date'] != null"));
        expect(result, contains('DateTime.fromMillisecondsSinceEpoch'));
      });

      test('generates fromJson with default values for ignored fields', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'isExpanded',
            columnName: 'is_expanded',
            dartType: 'bool',
            baseType: 'bool',
            isIgnored: true,
          ),
          const FieldInfo(
            dartName: 'tempNote',
            columnName: 'temp_note',
            dartType: 'String?',
            baseType: 'String',
            isIgnored: true,
            isNullable: true,
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'Todo',
          'todos',
          fields,
          null,
          'auto',
        );

        // Ignored bool field should get false as default
        expect(result, contains('isExpanded: false'));

        // Ignored nullable String field should get null as default
        expect(result, contains('tempNote: null'));
      });

      test('generates toJson with type conversions', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'completed',
            columnName: 'completed',
            dartType: 'bool',
            baseType: 'bool',
          ),
          const FieldInfo(
            dartName: 'dueDate',
            columnName: 'due_date',
            dartType: 'DateTime?',
            baseType: 'DateTime',
            isNullable: true,
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'Todo',
          'todos',
          fields,
          null,
          'auto',
        );

        // toJson should have bool to int conversion
        expect(result, contains('model.completed ? 1 : 0'));

        // toJson should have nullable DateTime to epoch conversion
        expect(
          result,
          contains('model.dueDate?.toUtc().millisecondsSinceEpoch'),
        );
      });

      test('generates toJson that excludes ignored fields', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'isExpanded',
            columnName: 'is_expanded',
            dartType: 'bool',
            baseType: 'bool',
            isIgnored: true,
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'Todo',
          'todos',
          fields,
          null,
          'auto',
        );

        // toJson should NOT contain the ignored field
        expect(result, isNot(contains("'is_expanded'")));
        expect(result, isNot(contains('model.isExpanded')));
      });

      test('generates getId method using the primary key field', () {
        final fields = [
          const FieldInfo(
            dartName: 'uuid',
            columnName: 'uuid',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'name',
            columnName: 'name',
            dartType: 'String',
            baseType: 'String',
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'User',
          'users',
          fields,
          null,
          'auto',
        );

        expect(result, contains('String getId(User model) => model.uuid'));
      });

      test('generates nullable column definitions', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'bio',
            columnName: 'bio',
            dartType: 'String?',
            baseType: 'String',
            isNullable: true,
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'User',
          'users',
          fields,
          null,
          'auto',
        );

        expect(result, contains("name: 'bio'"));
        expect(result, contains('nullable: true'));
      });
    });

    group('FieldInfo', () {
      test('stores all properties correctly', () {
        const field = FieldInfo(
          dartName: 'title',
          columnName: 'title',
          dartType: 'String',
          baseType: 'String',
          isPrimaryKey: false,
          isIndexed: true,
          isIgnored: false,
          isNullable: false,
          autoGenerate: true,
        );

        expect(field.dartName, 'title');
        expect(field.columnName, 'title');
        expect(field.dartType, 'String');
        expect(field.baseType, 'String');
        expect(field.isPrimaryKey, false);
        expect(field.isIndexed, true);
        expect(field.isIgnored, false);
        expect(field.isNullable, false);
        expect(field.autoGenerate, true);
      });

      test('defaults are correct', () {
        const field = FieldInfo(
          dartName: 'x',
          columnName: 'x',
          dartType: 'int',
          baseType: 'int',
        );

        expect(field.isPrimaryKey, false);
        expect(field.isIndexed, false);
        expect(field.isIgnored, false);
        expect(field.isNullable, false);
        expect(field.autoGenerate, true);
        expect(field.defaultValueExpression, isNull);
        expect(field.conflictStrategy, isNull);
        expect(field.isBelongsTo, false);
        expect(field.foreignKeyTable, isNull);
        expect(field.foreignKeyColumn, isNull);
      });
    });

    group('full schema generation scenario', () {
      test('generates complete Todo schema', () {
        final fields = [
          const FieldInfo(
            dartName: 'id',
            columnName: 'id',
            dartType: 'String',
            baseType: 'String',
            isPrimaryKey: true,
          ),
          const FieldInfo(
            dartName: 'title',
            columnName: 'title',
            dartType: 'String',
            baseType: 'String',
            isIndexed: true,
          ),
          const FieldInfo(
            dartName: 'completed',
            columnName: 'completed',
            dartType: 'bool',
            baseType: 'bool',
          ),
          const FieldInfo(
            dartName: 'dueDate',
            columnName: 'due_date',
            dartType: 'DateTime?',
            baseType: 'DateTime',
            isNullable: true,
          ),
          const FieldInfo(
            dartName: 'isExpanded',
            columnName: 'is_expanded',
            dartType: 'bool',
            baseType: 'bool',
            isIgnored: true,
          ),
          const FieldInfo(
            dartName: 'priority',
            columnName: 'priority',
            dartType: 'int',
            baseType: 'int',
          ),
        ];

        final result = SyncModelGenerator.generateSchema(
          'Todo',
          'todos',
          fields,
          null,
          'auto',
        );

        // Schema class declaration
        expect(result, contains('class TodoSchema extends ModelSchema<Todo>'));

        // Model and table names
        expect(result, contains("modelName => 'Todo'"));
        expect(result, contains("tableName => 'todos'"));

        // Columns: 5 non-ignored fields
        expect(result, contains("name: 'id'"));
        expect(result, contains("name: 'title'"));
        expect(result, contains("name: 'completed'"));
        expect(result, contains("name: 'due_date'"));
        expect(result, contains("name: 'priority'"));
        // is_expanded should NOT be in columns
        expect(result, isNot(contains("name: 'is_expanded'")));

        // Index for title
        expect(result, contains("name: 'idx_todos_title'"));

        // fromJson has all fields including ignored with defaults
        expect(result, contains('isExpanded: false'));

        // toJson excludes ignored fields
        final toJsonSection = result.substring(
          result.indexOf('Map<String, dynamic> toJson'),
        );
        expect(toJsonSection, isNot(contains('is_expanded')));

        // getId
        expect(result, contains('getId(Todo model) => model.id'));
      });
    });
  });

  group('Integration: TypeMapper + generator schema', () {
    test('column type codes match expected SQLite types', () {
      // Verify the type mapper outputs used in generated code are valid
      final typeMappings = {
        'String': 'SqliteType.text',
        'int': 'SqliteType.integer',
        'double': 'SqliteType.real',
        'bool': 'SqliteType.integer',
        'DateTime': 'SqliteType.integer',
      };

      for (final entry in typeMappings.entries) {
        expect(
          TypeMapper.getSqliteTypeName(entry.key),
          entry.value,
          reason: '${entry.key} should map to ${entry.value}',
        );
      }
    });

    test('fromJson and toJson expressions are inverses for basic types', () {
      // For a String field, toJson is passthrough and fromJson casts
      final stringToJson = TypeMapper.toJsonExpression(
        'model.name',
        'String',
        false,
      );
      expect(stringToJson, 'model.name');

      final stringFromJson = TypeMapper.fromJsonExpression(
        "json['name']",
        'String',
        false,
      );
      expect(stringFromJson, "json['name'] as String");
    });

    test('bool roundtrip: Dart -> int -> Dart', () {
      // bool -> int
      final toJson = TypeMapper.toJsonExpression('model.active', 'bool', false);
      expect(toJson, 'model.active ? 1 : 0');

      // int -> bool
      final fromJson = TypeMapper.fromJsonExpression(
        "json['active']",
        'bool',
        false,
      );
      expect(fromJson, "(json['active'] as int) != 0");
    });

    test('DateTime roundtrip: Dart -> epoch -> Dart', () {
      // DateTime -> epoch millis
      final toJson = TypeMapper.toJsonExpression(
        'model.created',
        'DateTime',
        false,
      );
      expect(toJson, 'model.created.toUtc().millisecondsSinceEpoch');

      // epoch millis -> DateTime
      final fromJson = TypeMapper.fromJsonExpression(
        "json['created']",
        'DateTime',
        false,
      );
      expect(fromJson, contains('DateTime.fromMillisecondsSinceEpoch'));
      expect(fromJson, contains('isUtc: true'));
    });
  });
}
