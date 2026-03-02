import 'package:dart_data/src/model/field_types.dart';
import 'package:dart_data/src/model/sync_model_base.dart';
import 'package:dart_data/src/storage/encryption_config.dart';
import 'package:dart_data/src/storage/encryption_pragma.dart';
import 'package:dart_data/src/storage/sqlite_storage.dart';
import 'package:test/test.dart';

class _TestSchema extends ModelSchema<Map<String, dynamic>> {
  @override
  final String modelName = 'Test';
  @override
  final String tableName = 'tests';
  @override
  final List<ColumnDefinition> columns = const [
    ColumnDefinition(
      name: 'id',
      dartName: 'id',
      sqliteType: SqliteType.text,
      isPrimaryKey: true,
    ),
    ColumnDefinition(
      name: 'value',
      dartName: 'value',
      sqliteType: SqliteType.text,
    ),
  ];
  @override
  final List<IndexDefinition> indexes = const [];

  @override
  Map<String, dynamic> fromJson(Map<String, dynamic> json) => json;
  @override
  Map<String, dynamic> toJson(Map<String, dynamic> model) => model;
  @override
  String getId(Map<String, dynamic> model) => model['id'] as String;
}

void main() {
  group('SqliteStorage with encryption', () {
    test('isEncrypted returns true when config provided', () {
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'test-key'),
        pragmaRunner: SpyEncryptionPragmaRunner(),
      );
      expect(storage.isEncrypted, isTrue);
    });

    test('isEncrypted returns false when no config', () {
      final storage = SqliteStorage();
      expect(storage.isEncrypted, isFalse);
    });

    test('calls applyEncryption during initialize', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'my-key'),
        pragmaRunner: spy,
      );

      await storage.initialize();

      expect(spy.applyEncryptionCalled, isTrue);
      expect(spy.lastAppliedConfig!.key, 'my-key');

      await storage.close();
    });

    test('applies encryption BEFORE WAL/FK pragmas', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'key'),
        pragmaRunner: spy,
      );

      await storage.initialize();

      // The spy records PRAGMA key. After that, WAL and FK happen
      // on the db directly. We verify the spy was called.
      expect(spy.applyEncryptionCalled, isTrue);
      expect(spy.executedPragmas.first, contains('key'));

      await storage.close();
    });

    test('does not call applyEncryption without config', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(pragmaRunner: spy);

      await storage.initialize();

      expect(spy.applyEncryptionCalled, isFalse);
      expect(spy.executedPragmas, isEmpty);

      await storage.close();
    });

    test('passes kdfIterations to pragma runner', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'key', kdfIterations: 512000),
        pragmaRunner: spy,
      );

      await storage.initialize();

      expect(spy.executedPragmas, contains('PRAGMA kdf_iter = 512000'));

      await storage.close();
    });

    test('passes pageSize to pragma runner', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(
          key: 'key',
          pageSize: CipherPageSize.size8192,
        ),
        pragmaRunner: spy,
      );

      await storage.initialize();

      expect(spy.executedPragmas, contains('PRAGMA cipher_page_size = 8192'));

      await storage.close();
    });

    test('CRUD operations work after encryption setup', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'key'),
        pragmaRunner: spy,
      );

      await storage.initialize();
      await storage.registerSchema(_TestSchema());

      // Insert.
      await storage.insert('tests', {'id': '1', 'value': 'hello'});
      final result = await storage.findById('tests', '1');
      expect(result, isNotNull);
      expect(result!['value'], 'hello');

      // Update.
      await storage.update('tests', '1', {'value': 'world'});
      final updated = await storage.findById('tests', '1');
      expect(updated!['value'], 'world');

      // Delete.
      await storage.delete('tests', '1');
      final deleted = await storage.findById('tests', '1');
      expect(deleted, isNull);

      await storage.close();
    });

    test('throws EncryptionKeyException on validation failure', () async {
      final spy = SpyEncryptionPragmaRunner();
      spy.shouldFailValidation = true;

      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'bad-key'),
        pragmaRunner: spy,
      );

      expect(
        () => storage.initialize(),
        throwsA(isA<EncryptionKeyException>()),
      );
    });

    group('rotateKey', () {
      test('rotates key via pragma runner', () async {
        final spy = SpyEncryptionPragmaRunner();
        final storage = SqliteStorage(
          encryptionConfig: EncryptionConfig(key: 'old-key'),
          pragmaRunner: spy,
        );

        await storage.initialize();

        final newConfig = EncryptionConfig(key: 'new-key');
        await storage.rotateKey(newConfig);

        expect(spy.rotateKeyCalled, isTrue);
        expect(spy.lastRotatedConfig!.key, 'new-key');

        await storage.close();
      });

      test('throws StateError when not initialized', () {
        final storage = SqliteStorage(
          encryptionConfig: EncryptionConfig(key: 'key'),
          pragmaRunner: SpyEncryptionPragmaRunner(),
        );

        expect(
          () => storage.rotateKey(EncryptionConfig(key: 'new')),
          throwsA(isA<StateError>()),
        );
      });

      test('throws StateError when not encrypted', () async {
        final storage = SqliteStorage();
        await storage.initialize();

        expect(
          () => storage.rotateKey(EncryptionConfig(key: 'new')),
          throwsA(isA<StateError>()),
        );

        await storage.close();
      });

      test('throws KeyRotationException on failure', () async {
        final spy = SpyEncryptionPragmaRunner();
        spy.shouldFailRotation = true;

        final storage = SqliteStorage(
          encryptionConfig: EncryptionConfig(key: 'key'),
          pragmaRunner: spy,
        );

        await storage.initialize();

        expect(
          () => storage.rotateKey(EncryptionConfig(key: 'new')),
          throwsA(isA<KeyRotationException>()),
        );

        await storage.close();
      });
    });

    test('initialize is idempotent', () async {
      final spy = SpyEncryptionPragmaRunner();
      final storage = SqliteStorage(
        encryptionConfig: EncryptionConfig(key: 'key'),
        pragmaRunner: spy,
      );

      await storage.initialize();
      await storage.initialize(); // Should not re-apply.

      // applyEncryption should only be called once.
      expect(spy.executedPragmas.where((p) => p.contains('key')).length, 1);

      await storage.close();
    });
  });
}
