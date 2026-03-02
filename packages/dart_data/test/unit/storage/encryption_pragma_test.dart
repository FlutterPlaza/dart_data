import 'package:dart_data/src/storage/encryption_config.dart';
import 'package:dart_data/src/storage/encryption_pragma.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  group('EncryptionPragmaRunner', () {
    late Database db;

    setUp(() {
      db = sqlite3.open(':memory:');
    });

    tearDown(() {
      db.dispose();
    });

    group('applyEncryption', () {
      // Note: Standard sqlite3 is not compiled with SQLCipher,
      // so PRAGMA key is a no-op (doesn't error, doesn't encrypt).
      // These tests verify the PRAGMAs are executed.

      test('executes PRAGMA key', () {
        final runner = EncryptionPragmaRunner();
        final config = EncryptionConfig(key: 'test-key');

        runner.applyEncryption(db, config);

        expect(runner.executedPragmas, contains("PRAGMA key = 'test-key'"));
      });

      test('executes PRAGMA kdf_iter when set', () {
        final runner = EncryptionPragmaRunner();
        final config = EncryptionConfig(key: 'key', kdfIterations: 512000);

        runner.applyEncryption(db, config);

        expect(runner.executedPragmas, contains('PRAGMA kdf_iter = 512000'));
      });

      test('skips PRAGMA kdf_iter when not set', () {
        final runner = EncryptionPragmaRunner();
        final config = EncryptionConfig(key: 'key');

        runner.applyEncryption(db, config);

        expect(
          runner.executedPragmas.any((p) => p.startsWith('PRAGMA kdf_iter')),
          isFalse,
        );
      });

      test('executes PRAGMA cipher_page_size when set', () {
        final runner = EncryptionPragmaRunner();
        final config = EncryptionConfig(
          key: 'key',
          pageSize: CipherPageSize.size8192,
        );

        runner.applyEncryption(db, config);

        expect(
          runner.executedPragmas,
          contains('PRAGMA cipher_page_size = 8192'),
        );
      });

      test('skips PRAGMA cipher_page_size when not set', () {
        final runner = EncryptionPragmaRunner();
        final config = EncryptionConfig(key: 'key');

        runner.applyEncryption(db, config);

        expect(
          runner.executedPragmas.any(
            (p) => p.startsWith('PRAGMA cipher_page_size'),
          ),
          isFalse,
        );
      });

      test('escapes single quotes in key', () {
        final runner = EncryptionPragmaRunner();
        final config = EncryptionConfig(key: "it's a key");

        runner.applyEncryption(db, config);

        expect(runner.executedPragmas, contains("PRAGMA key = 'it''s a key'"));
      });

      test('records all pragmas in order', () {
        final runner = EncryptionPragmaRunner();
        final config = EncryptionConfig(
          key: 'key',
          kdfIterations: 100,
          pageSize: CipherPageSize.size4096,
        );

        runner.applyEncryption(db, config);

        expect(runner.executedPragmas.length, greaterThanOrEqualTo(3));
        // Key should be first.
        expect(runner.executedPragmas[0], startsWith('PRAGMA key'));
      });
    });

    group('rotateKey', () {
      test('executes PRAGMA rekey', () {
        final runner = EncryptionPragmaRunner();
        final newConfig = EncryptionConfig(key: 'new-key');

        // On standard sqlite3, rekey is a no-op.
        runner.rotateKey(db, newConfig);

        expect(runner.executedPragmas, contains("PRAGMA rekey = 'new-key'"));
      });

      test('includes kdfIterations in rotation', () {
        final runner = EncryptionPragmaRunner();
        final newConfig = EncryptionConfig(key: 'new-key', kdfIterations: 300);

        runner.rotateKey(db, newConfig);

        expect(runner.executedPragmas, contains('PRAGMA kdf_iter = 300'));
      });

      test('includes pageSize in rotation', () {
        final runner = EncryptionPragmaRunner();
        final newConfig = EncryptionConfig(
          key: 'new-key',
          pageSize: CipherPageSize.size16384,
        );

        runner.rotateKey(db, newConfig);

        expect(
          runner.executedPragmas,
          contains('PRAGMA cipher_page_size = 16384'),
        );
      });
    });

    group('isEncrypted', () {
      test('returns false for unencrypted database', () {
        final runner = EncryptionPragmaRunner();
        expect(runner.isEncrypted(db), isFalse);
      });
    });
  });

  group('SpyEncryptionPragmaRunner', () {
    late Database db;

    setUp(() {
      db = sqlite3.open(':memory:');
    });

    tearDown(() {
      db.dispose();
    });

    test('records applyEncryption call', () {
      final spy = SpyEncryptionPragmaRunner();
      spy.applyEncryption(db, EncryptionConfig(key: 'key'));

      expect(spy.applyEncryptionCalled, isTrue);
      expect(spy.lastAppliedConfig!.key, 'key');
    });

    test('records pragmas without executing real ones', () {
      final spy = SpyEncryptionPragmaRunner();
      spy.applyEncryption(
        db,
        EncryptionConfig(
          key: 'key',
          kdfIterations: 100,
          pageSize: CipherPageSize.size4096,
        ),
      );

      expect(spy.executedPragmas, contains("PRAGMA key = '***'"));
      expect(spy.executedPragmas, contains('PRAGMA kdf_iter = 100'));
      expect(spy.executedPragmas, contains('PRAGMA cipher_page_size = 4096'));
    });

    test('can simulate validation failure', () {
      final spy = SpyEncryptionPragmaRunner();
      spy.shouldFailValidation = true;

      expect(
        () => spy.applyEncryption(db, EncryptionConfig(key: 'bad-key')),
        throwsA(isA<EncryptionKeyException>()),
      );
    });

    test('records rotateKey call', () {
      final spy = SpyEncryptionPragmaRunner();
      spy.rotateKey(db, EncryptionConfig(key: 'new-key'));

      expect(spy.rotateKeyCalled, isTrue);
      expect(spy.lastRotatedConfig!.key, 'new-key');
      expect(spy.executedPragmas, contains("PRAGMA rekey = '***'"));
    });

    test('can simulate rotation failure', () {
      final spy = SpyEncryptionPragmaRunner();
      spy.shouldFailRotation = true;

      expect(
        () => spy.rotateKey(db, EncryptionConfig(key: 'new-key')),
        throwsA(isA<KeyRotationException>()),
      );
    });
  });

  group('EncryptionKeyException', () {
    test('has message', () {
      const e = EncryptionKeyException('Bad key');
      expect(e.message, 'Bad key');
      expect(e.cause, isNull);
    });

    test('has cause', () {
      const e = EncryptionKeyException('Bad key', cause: 'root');
      expect(e.cause, 'root');
    });

    test('toString includes message', () {
      const e = EncryptionKeyException('Bad key');
      expect(e.toString(), contains('Bad key'));
    });

    test('toString includes cause', () {
      const e = EncryptionKeyException('Bad key', cause: 'root');
      expect(e.toString(), contains('root'));
    });
  });

  group('KeyRotationException', () {
    test('has message', () {
      const e = KeyRotationException('Failed');
      expect(e.message, 'Failed');
    });

    test('toString includes message and cause', () {
      const e = KeyRotationException('Failed', cause: 'err');
      expect(e.toString(), contains('Failed'));
      expect(e.toString(), contains('err'));
    });
  });
}
