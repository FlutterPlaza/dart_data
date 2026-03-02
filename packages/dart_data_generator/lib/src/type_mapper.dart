/// Utility for mapping Dart types to SQLite types and generating
/// serialization/deserialization code.
///
/// This class provides static methods used by the [SyncModelGenerator]
/// to produce correct type conversions between Dart objects,
/// JSON maps, and SQLite-compatible values.
class TypeMapper {
  /// Returns the SqliteType enum expression string for a Dart type.
  ///
  /// The returned string is a code snippet referencing the
  /// `SqliteType` enum from `dart_data`.
  ///
  /// Examples:
  /// - `String` -> `SqliteType.text`
  /// - `int` -> `SqliteType.integer`
  /// - `bool` -> `SqliteType.integer` (SQLite stores bools as 0/1)
  /// - `DateTime` -> `SqliteType.integer` (stored as epoch millis)
  /// - Unknown types -> `SqliteType.text` (JSON-encoded fallback)
  static String getSqliteTypeName(String dartType) {
    switch (stripNullability(dartType)) {
      case 'String':
        return 'SqliteType.text';
      case 'int':
        return 'SqliteType.integer';
      case 'double':
        return 'SqliteType.real';
      case 'bool':
        return 'SqliteType.integer';
      case 'DateTime':
        return 'SqliteType.integer';
      default:
        return 'SqliteType.text'; // JSON-encoded fallback
    }
  }

  /// Generates a Dart expression that deserializes a JSON value
  /// into the appropriate Dart type.
  ///
  /// [jsonAccess] is the code snippet to access the raw JSON value,
  /// e.g. `json['field_name']`.
  ///
  /// [dartType] is the Dart type name, e.g. `String`, `int`, `DateTime?`.
  ///
  /// [nullable] indicates whether the field is nullable (from annotation
  /// or type system).
  static String fromJsonExpression(
    String jsonAccess,
    String dartType,
    bool nullable,
  ) {
    final baseType = stripNullability(dartType);
    final isNullable = nullable || dartType.endsWith('?');

    switch (baseType) {
      case 'String':
        return isNullable ? '$jsonAccess as String?' : '$jsonAccess as String';
      case 'int':
        return isNullable ? '$jsonAccess as int?' : '$jsonAccess as int';
      case 'double':
        return isNullable
            ? '($jsonAccess as num?)?.toDouble()'
            : '($jsonAccess as num).toDouble()';
      case 'bool':
        if (isNullable) {
          return '$jsonAccess != null ? ($jsonAccess as int) != 0 : null';
        }
        return '($jsonAccess as int) != 0';
      case 'DateTime':
        if (isNullable) {
          return '$jsonAccess != null '
              '? DateTime.fromMillisecondsSinceEpoch('
              '$jsonAccess as int, isUtc: true) '
              ': null';
        }
        return 'DateTime.fromMillisecondsSinceEpoch('
            '$jsonAccess as int, isUtc: true)';
      default:
        return jsonAccess; // Pass through for unknown types
    }
  }

  /// Generates a Dart expression that serializes a Dart value
  /// into a JSON-compatible (SQLite-compatible) value.
  ///
  /// [fieldAccess] is the code snippet to access the Dart field,
  /// e.g. `model.fieldName`.
  ///
  /// [dartType] is the Dart type name, e.g. `String`, `bool`, `DateTime?`.
  ///
  /// [nullable] indicates whether the field is nullable.
  static String toJsonExpression(
    String fieldAccess,
    String dartType,
    bool nullable,
  ) {
    final baseType = stripNullability(dartType);
    final isNullable = nullable || dartType.endsWith('?');

    switch (baseType) {
      case 'String':
      case 'int':
      case 'double':
        return fieldAccess;
      case 'bool':
        if (isNullable) {
          return '$fieldAccess != null ? ($fieldAccess! ? 1 : 0) : null';
        }
        return '$fieldAccess ? 1 : 0';
      case 'DateTime':
        if (isNullable) {
          return '$fieldAccess?.toUtc().millisecondsSinceEpoch';
        }
        return '$fieldAccess.toUtc().millisecondsSinceEpoch';
      default:
        return fieldAccess;
    }
  }

  /// Converts a camelCase Dart field name to snake_case for use as
  /// a database column name.
  ///
  /// Examples:
  /// - `dueDate` -> `due_date`
  /// - `createdAt` -> `created_at`
  /// - `simple` -> `simple`
  /// - `myURLParser` -> `my_u_r_l_parser`
  static String toSnakeCase(String name) {
    return name.replaceAllMapped(
      RegExp(r'[A-Z]'),
      (match) => '_${match.group(0)!.toLowerCase()}',
    );
  }

  /// Converts a PascalCase class name to a snake_case table name.
  ///
  /// Unlike [toSnakeCase], this also handles the leading uppercase letter
  /// by not prefixing it with an underscore.
  ///
  /// Examples:
  /// - `Todo` -> `todo`
  /// - `TodoItem` -> `todo_item`
  /// - `HTTPRequest` -> `h_t_t_p_request`
  static String classNameToTableName(String className) {
    final snaked = toSnakeCase(className);
    // Remove leading underscore if the first char was uppercase
    if (snaked.startsWith('_')) {
      return snaked.substring(1);
    }
    return snaked;
  }

  /// Strips the trailing `?` from a nullable type name.
  ///
  /// Returns the type name unchanged if it is not nullable.
  static String stripNullability(String type) {
    return type.endsWith('?') ? type.substring(0, type.length - 1) : type;
  }

  /// Returns the default value expression for a given Dart type.
  ///
  /// Used when a `@SyncIgnore` field must be given a value in `fromJson`
  /// but has no stored data.
  static String defaultValueForType(String dartType) {
    final baseType = stripNullability(dartType);
    final isNullable = dartType.endsWith('?');

    if (isNullable) return 'null';

    switch (baseType) {
      case 'String':
        return "''";
      case 'int':
        return '0';
      case 'double':
        return '0.0';
      case 'bool':
        return 'false';
      case 'DateTime':
        return 'DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)';
      default:
        return "''"; // Fallback
    }
  }
}
