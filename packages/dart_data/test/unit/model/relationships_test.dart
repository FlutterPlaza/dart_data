import 'package:dart_data/src/model/relationships.dart';
import 'package:test/test.dart';

void main() {
  group('BelongsTo', () {
    test('has correct defaults', () {
      const annotation = BelongsTo();
      expect(annotation.foreignKey, isNull);
      expect(annotation.eager, isFalse);
      expect(annotation.inverseName, isNull);
    });

    test('accepts custom values', () {
      const annotation = BelongsTo(
        foreignKey: 'author_id',
        eager: true,
        inverseName: 'posts',
      );
      expect(annotation.foreignKey, 'author_id');
      expect(annotation.eager, isTrue);
      expect(annotation.inverseName, 'posts');
    });

    test('is const constructible', () {
      const a = BelongsTo();
      const b = BelongsTo();
      expect(identical(a, b), isTrue);
    });
  });

  group('HasMany', () {
    test('has correct defaults', () {
      const annotation = HasMany();
      expect(annotation.foreignKey, isNull);
      expect(annotation.eager, isFalse);
      expect(annotation.cascade, isFalse);
      expect(annotation.inverseName, isNull);
    });

    test('accepts custom values', () {
      const annotation = HasMany(
        foreignKey: 'post_id',
        eager: true,
        cascade: true,
        inverseName: 'post',
      );
      expect(annotation.foreignKey, 'post_id');
      expect(annotation.eager, isTrue);
      expect(annotation.cascade, isTrue);
      expect(annotation.inverseName, 'post');
    });

    test('is const constructible', () {
      const a = HasMany();
      const b = HasMany();
      expect(identical(a, b), isTrue);
    });
  });

  group('HasOne', () {
    test('has correct defaults', () {
      const annotation = HasOne();
      expect(annotation.foreignKey, isNull);
      expect(annotation.eager, isFalse);
      expect(annotation.cascade, isFalse);
      expect(annotation.inverseName, isNull);
    });

    test('accepts custom values', () {
      const annotation = HasOne(
        foreignKey: 'user_id',
        eager: true,
        cascade: true,
        inverseName: 'user',
      );
      expect(annotation.foreignKey, 'user_id');
      expect(annotation.eager, isTrue);
      expect(annotation.cascade, isTrue);
      expect(annotation.inverseName, 'user');
    });

    test('is const constructible', () {
      const a = HasOne();
      const b = HasOne();
      expect(identical(a, b), isTrue);
    });
  });
}
