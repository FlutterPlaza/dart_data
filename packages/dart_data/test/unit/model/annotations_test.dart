import 'package:test/test.dart';
import 'package:dart_data/src/model/annotations.dart';

void main() {
  group('ConflictStrategy enum', () {
    test('has all expected values', () {
      expect(ConflictStrategy.values, hasLength(6));
      expect(ConflictStrategy.values, contains(ConflictStrategy.lastWriteWins));
      expect(ConflictStrategy.values, contains(ConflictStrategy.serverWins));
      expect(ConflictStrategy.values, contains(ConflictStrategy.clientWins));
      expect(
        ConflictStrategy.values,
        contains(ConflictStrategy.fieldLevelMerge),
      );
      expect(ConflictStrategy.values, contains(ConflictStrategy.threeWayMerge));
      expect(ConflictStrategy.values, contains(ConflictStrategy.manual));
    });
  });

  group('SyncPolicy enum', () {
    test('has all expected values', () {
      expect(SyncPolicy.values, hasLength(3));
      expect(SyncPolicy.values, contains(SyncPolicy.auto));
      expect(SyncPolicy.values, contains(SyncPolicy.manual));
      expect(SyncPolicy.values, contains(SyncPolicy.periodic));
    });
  });

  group('SyncModel', () {
    test('can be constructed with default values', () {
      const annotation = SyncModel();
      expect(annotation.tableName, isNull);
      expect(annotation.conflictStrategy, isNull);
      expect(annotation.syncPolicy, SyncPolicy.auto);
      expect(annotation.syncInterval, isNull);
    });

    test('can be constructed with custom values', () {
      const annotation = SyncModel(
        tableName: 'users',
        conflictStrategy: ConflictStrategy.serverWins,
        syncPolicy: SyncPolicy.periodic,
        syncInterval: Duration(minutes: 5),
      );
      expect(annotation.tableName, 'users');
      expect(annotation.conflictStrategy, ConflictStrategy.serverWins);
      expect(annotation.syncPolicy, SyncPolicy.periodic);
      expect(annotation.syncInterval, const Duration(minutes: 5));
    });

    test('is immutable (const constructible)', () {
      // This compiles only if the constructor is truly const
      const a = SyncModel();
      const b = SyncModel();
      expect(identical(a, b), isTrue);
    });
  });

  group('SyncField', () {
    test('can be constructed with default values', () {
      const annotation = SyncField();
      expect(annotation.index, isFalse);
      expect(annotation.nullable, isFalse);
      expect(annotation.columnName, isNull);
      expect(annotation.conflictStrategy, isNull);
      expect(annotation.defaultValue, isNull);
    });

    test('can be constructed with custom values', () {
      const annotation = SyncField(
        index: true,
        nullable: true,
        columnName: 'user_name',
        conflictStrategy: ConflictStrategy.clientWins,
        defaultValue: 'unknown',
      );
      expect(annotation.index, isTrue);
      expect(annotation.nullable, isTrue);
      expect(annotation.columnName, 'user_name');
      expect(annotation.conflictStrategy, ConflictStrategy.clientWins);
      expect(annotation.defaultValue, 'unknown');
    });

    test('is immutable (const constructible)', () {
      const a = SyncField();
      const b = SyncField();
      expect(identical(a, b), isTrue);
    });
  });

  group('SyncId', () {
    test('can be constructed with default values', () {
      const annotation = SyncId();
      expect(annotation.autoGenerate, isTrue);
    });

    test('can be constructed with custom values', () {
      const annotation = SyncId(autoGenerate: false);
      expect(annotation.autoGenerate, isFalse);
    });

    test('is immutable (const constructible)', () {
      const a = SyncId();
      const b = SyncId();
      expect(identical(a, b), isTrue);
    });
  });

  group('SyncIgnore', () {
    test('can be constructed with default values', () {
      const annotation = SyncIgnore();
      expect(annotation, isA<SyncIgnore>());
    });

    test('is immutable (const constructible)', () {
      const a = SyncIgnore();
      const b = SyncIgnore();
      expect(identical(a, b), isTrue);
    });
  });

  group('SyncIndex', () {
    test('can be constructed with default values', () {
      const annotation = SyncIndex();
      expect(annotation.unique, isFalse);
      expect(annotation.composite, isNull);
    });

    test('can be constructed with custom values', () {
      const annotation = SyncIndex(
        unique: true,
        composite: ['first_name', 'last_name'],
      );
      expect(annotation.unique, isTrue);
      expect(annotation.composite, ['first_name', 'last_name']);
    });

    test('is immutable (const constructible)', () {
      const a = SyncIndex();
      const b = SyncIndex();
      expect(identical(a, b), isTrue);
    });
  });
}
