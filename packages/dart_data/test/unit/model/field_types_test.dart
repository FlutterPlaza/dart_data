import 'package:dart_data/src/model/field_types.dart';
import 'package:test/test.dart';

void main() {
  group('FieldTypeRegistry', () {
    test('String maps to TEXT', () {
      expect(FieldTypeRegistry.getSqliteType(String), SqliteType.text);
    });

    test('int maps to INTEGER', () {
      expect(FieldTypeRegistry.getSqliteType(int), SqliteType.integer);
    });

    test('double maps to REAL', () {
      expect(FieldTypeRegistry.getSqliteType(double), SqliteType.real);
    });

    test('bool maps to INTEGER', () {
      expect(FieldTypeRegistry.getSqliteType(bool), SqliteType.integer);
    });

    test('DateTime maps to INTEGER', () {
      expect(FieldTypeRegistry.getSqliteType(DateTime), SqliteType.integer);
    });

    test('unknown types default to TEXT', () {
      expect(FieldTypeRegistry.getSqliteType(Uri), SqliteType.text);
      expect(FieldTypeRegistry.getSqliteType(List), SqliteType.text);
      expect(FieldTypeRegistry.getSqliteType(Map), SqliteType.text);
    });

    test('isSupported returns true for known types', () {
      expect(FieldTypeRegistry.isSupported(String), isTrue);
      expect(FieldTypeRegistry.isSupported(int), isTrue);
      expect(FieldTypeRegistry.isSupported(double), isTrue);
      expect(FieldTypeRegistry.isSupported(bool), isTrue);
      expect(FieldTypeRegistry.isSupported(DateTime), isTrue);
    });

    test('isSupported returns false for unknown types', () {
      expect(FieldTypeRegistry.isSupported(Uri), isFalse);
      expect(FieldTypeRegistry.isSupported(List), isFalse);
      expect(FieldTypeRegistry.isSupported(Map), isFalse);
    });
  });

  group('SqliteType', () {
    test('has correct SQL strings', () {
      expect(SqliteType.text.sql, 'TEXT');
      expect(SqliteType.integer.sql, 'INTEGER');
      expect(SqliteType.real.sql, 'REAL');
      expect(SqliteType.blob.sql, 'BLOB');
    });
  });

  group('DateTimeConverter', () {
    late DateTimeConverter converter;

    setUp(() {
      converter = DateTimeConverter();
    });

    test('toSqlite converts DateTime to milliseconds since epoch', () {
      final dt = DateTime.utc(2024, 1, 15, 12, 30, 0);
      final result = converter.toSqlite(dt);
      expect(result, dt.millisecondsSinceEpoch);
    });

    test('fromSqlite converts milliseconds since epoch to DateTime', () {
      final dt = DateTime.utc(2024, 1, 15, 12, 30, 0);
      final millis = dt.millisecondsSinceEpoch;
      final result = converter.fromSqlite(millis);
      expect(result, dt);
    });

    test('toSqlite and fromSqlite roundtrip correctly', () {
      final original = DateTime.utc(2024, 6, 15, 10, 0, 0);
      final sqliteValue = converter.toSqlite(original);
      final restored = converter.fromSqlite(sqliteValue);
      expect(restored, original);
    });

    test('toJson converts DateTime to ISO 8601 string', () {
      final dt = DateTime.utc(2024, 1, 15, 12, 30, 0);
      final result = converter.toJson(dt);
      expect(result, dt.toIso8601String());
      expect(result, isA<String>());
    });

    test('fromJson converts ISO 8601 string to DateTime', () {
      const iso = '2024-01-15T12:30:00.000Z';
      final result = converter.fromJson(iso);
      expect(result, DateTime.utc(2024, 1, 15, 12, 30, 0));
    });

    test('toJson and fromJson roundtrip correctly', () {
      final original = DateTime.utc(2024, 6, 15, 10, 0, 0);
      final jsonValue = converter.toJson(original);
      final restored = converter.fromJson(jsonValue);
      expect(restored, original);
    });
  });

  group('BoolConverter', () {
    late BoolConverter converter;

    setUp(() {
      converter = BoolConverter();
    });

    test('toSqlite converts true to 1', () {
      expect(converter.toSqlite(true), 1);
    });

    test('toSqlite converts false to 0', () {
      expect(converter.toSqlite(false), 0);
    });

    test('fromSqlite converts 1 to true', () {
      expect(converter.fromSqlite(1), isTrue);
    });

    test('fromSqlite converts 0 to false', () {
      expect(converter.fromSqlite(0), isFalse);
    });

    test('fromSqlite converts non-zero to true', () {
      expect(converter.fromSqlite(42), isTrue);
      expect(converter.fromSqlite(-1), isTrue);
    });

    test('toSqlite and fromSqlite roundtrip correctly', () {
      expect(converter.fromSqlite(converter.toSqlite(true)), isTrue);
      expect(converter.fromSqlite(converter.toSqlite(false)), isFalse);
    });

    test('toJson converts bool to bool', () {
      expect(converter.toJson(true), isTrue);
      expect(converter.toJson(false), isFalse);
    });

    test('fromJson converts bool to bool', () {
      expect(converter.fromJson(true), isTrue);
      expect(converter.fromJson(false), isFalse);
    });

    test('toJson and fromJson roundtrip correctly', () {
      expect(converter.fromJson(converter.toJson(true)), isTrue);
      expect(converter.fromJson(converter.toJson(false)), isFalse);
    });
  });
}
