import 'package:dart_data/src/storage/encryption_config.dart';
import 'package:test/test.dart';

void main() {
  group('EncryptionConfig', () {
    test('creates with required key', () {
      final config = EncryptionConfig(key: 'my-secret-key');
      expect(config.key, 'my-secret-key');
      expect(config.kdfIterations, isNull);
      expect(config.pageSize, isNull);
    });

    test('creates with all parameters', () {
      final config = EncryptionConfig(
        key: 'my-key',
        kdfIterations: 512000,
        pageSize: CipherPageSize.size8192,
      );
      expect(config.key, 'my-key');
      expect(config.kdfIterations, 512000);
      expect(config.pageSize, CipherPageSize.size8192);
    });

    test('throws on empty key', () {
      expect(() => EncryptionConfig(key: ''), throwsA(isA<ArgumentError>()));
    });

    test('throws on non-positive kdfIterations', () {
      expect(
        () => EncryptionConfig(key: 'key', kdfIterations: 0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => EncryptionConfig(key: 'key', kdfIterations: -1),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('allows valid kdfIterations', () {
      final config = EncryptionConfig(key: 'key', kdfIterations: 1);
      expect(config.kdfIterations, 1);
    });

    test('copyWith replaces key', () {
      final original = EncryptionConfig(key: 'old-key');
      final copy = original.copyWith(key: 'new-key');
      expect(copy.key, 'new-key');
    });

    test('copyWith replaces kdfIterations', () {
      final original = EncryptionConfig(key: 'key', kdfIterations: 100);
      final copy = original.copyWith(kdfIterations: 200);
      expect(copy.kdfIterations, 200);
    });

    test('copyWith replaces pageSize', () {
      final original = EncryptionConfig(key: 'key');
      final copy = original.copyWith(pageSize: CipherPageSize.size16384);
      expect(copy.pageSize, CipherPageSize.size16384);
    });

    test('copyWith preserves original values when not specified', () {
      final original = EncryptionConfig(
        key: 'key',
        kdfIterations: 300,
        pageSize: CipherPageSize.size4096,
      );
      final copy = original.copyWith();
      expect(copy.key, 'key');
      expect(copy.kdfIterations, 300);
      expect(copy.pageSize, CipherPageSize.size4096);
    });

    test('toString does not expose key', () {
      final config = EncryptionConfig(key: 'super-secret');
      final str = config.toString();
      expect(str.contains('super-secret'), isFalse);
      expect(str.contains('***'), isTrue);
    });

    test('toString includes kdf and pageSize', () {
      final config = EncryptionConfig(
        key: 'key',
        kdfIterations: 512000,
        pageSize: CipherPageSize.size8192,
      );
      final str = config.toString();
      expect(str.contains('512000'), isTrue);
    });
  });

  group('CipherPageSize', () {
    test('has correct byte values', () {
      expect(CipherPageSize.size1024.bytes, 1024);
      expect(CipherPageSize.size4096.bytes, 4096);
      expect(CipherPageSize.size8192.bytes, 8192);
      expect(CipherPageSize.size16384.bytes, 16384);
    });

    test('has 4 variants', () {
      expect(CipherPageSize.values.length, 4);
    });

    test('all sizes are powers of 2', () {
      for (final size in CipherPageSize.values) {
        final bytes = size.bytes;
        expect(
          bytes > 0 && (bytes & (bytes - 1)) == 0,
          isTrue,
          reason: '${size.name} ($bytes) should be a power of 2',
        );
      }
    });
  });
}
