/// Maps Dart types to SQLite column types and JSON serialization
class FieldTypeRegistry {
  static const Map<Type, SqliteType> _typeMap = {
    String: SqliteType.text,
    int: SqliteType.integer,
    double: SqliteType.real,
    bool: SqliteType.integer, // SQLite uses 0/1 for bools
    DateTime: SqliteType.integer, // Store as milliseconds since epoch
    // Lists and Maps stored as JSON text
  };

  static SqliteType getSqliteType(Type dartType) {
    return _typeMap[dartType] ??
        SqliteType.text; // Default to text (JSON encoded)
  }

  static bool isSupported(Type dartType) {
    return _typeMap.containsKey(dartType);
  }
}

enum SqliteType {
  text('TEXT'),
  integer('INTEGER'),
  real('REAL'),
  blob('BLOB');

  final String sql;
  const SqliteType(this.sql);
}

/// Type converter interface for custom types
abstract class TypeConverter<T> {
  /// Convert from Dart type to SQLite-compatible type
  dynamic toSqlite(T value);

  /// Convert from SQLite type back to Dart type
  T fromSqlite(dynamic value);

  /// Convert from Dart type to JSON-compatible type
  dynamic toJson(T value);

  /// Convert from JSON type back to Dart type
  T fromJson(dynamic value);
}

/// Built-in converter for DateTime values
class DateTimeConverter extends TypeConverter<DateTime> {
  @override
  int toSqlite(DateTime value) => value.toUtc().millisecondsSinceEpoch;

  @override
  DateTime fromSqlite(dynamic value) =>
      DateTime.fromMillisecondsSinceEpoch(value as int, isUtc: true);

  @override
  String toJson(DateTime value) => value.toIso8601String();

  @override
  DateTime fromJson(dynamic value) => DateTime.parse(value as String);
}

/// Built-in converter for bool values
class BoolConverter extends TypeConverter<bool> {
  @override
  int toSqlite(bool value) => value ? 1 : 0;

  @override
  bool fromSqlite(dynamic value) => (value as int) != 0;

  @override
  bool toJson(bool value) => value;

  @override
  bool fromJson(dynamic value) => value as bool;
}
