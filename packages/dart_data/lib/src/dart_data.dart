import 'migration/migration.dart';
import 'migration/migration_engine.dart';
import 'model/sync_model_base.dart';
import 'repository/repository.dart';
import 'storage/encryption_config.dart';
import 'storage/encryption_pragma.dart';
import 'storage/sqlite_storage.dart';
import 'storage/storage_engine.dart';

/// Main entry point for the dart_data framework.
///
/// Provides initialization with local-only storage, optional encryption,
/// and automatic schema migration.
class DartData {
  static DartData? _instance;

  final StorageEngine _storage;
  final Map<Type, Repository<dynamic>> _repositories = {};
  final Map<Type, ModelSchema<dynamic>> _schemas = {};
  MigrationResult? _lastMigrationResult;

  DartData._(this._storage);

  /// Initialize dart_data with a storage engine.
  ///
  /// Usage:
  /// ```dart
  /// await DartData.initialize(
  ///   storage: SqliteStorage(path: 'app.db'),
  ///   schemas: [TodoSchema(), UserSchema()],
  ///   migrationConfig: MigrationConfig(schemaVersion: 2),
  ///   encryptionConfig: EncryptionConfig(key: 'my-key'),
  /// );
  /// ```
  static Future<DartData> initialize({
    StorageEngine? storage,
    String? databasePath,
    List<ModelSchema<dynamic>>? schemas,
    MigrationConfig? migrationConfig,
    EncryptionConfig? encryptionConfig,
    EncryptionPragmaRunner? pragmaRunner,
  }) async {
    final engine =
        storage ??
        SqliteStorage(
          path: databasePath ?? ':memory:',
          encryptionConfig: encryptionConfig,
          pragmaRunner: pragmaRunner,
        );
    await engine.initialize();

    final instance = DartData._(engine);

    if (schemas != null) {
      // Run migrations before registering schemas.
      if (migrationConfig != null && engine is SqliteStorage) {
        final migrationEngine = MigrationEngine(engine.db);
        instance._lastMigrationResult = await migrationEngine.migrate(
          schemas,
          migrationConfig,
        );
      }

      for (final schema in schemas) {
        await engine.registerSchema(schema);
        instance._schemas[schema.runtimeType] = schema;
      }
    }

    _instance = instance;
    return instance;
  }

  /// Get the singleton instance.
  static DartData get instance {
    if (_instance == null) {
      throw StateError(
        'DartData not initialized. Call DartData.initialize() first.',
      );
    }
    return _instance!;
  }

  /// Get or create a repository for a model type.
  Repository<T> repository<T>(ModelSchema<T> schema) {
    return _repositories.putIfAbsent(
          T,
          () => Repository<T>(schema: schema, storage: _storage),
        )
        as Repository<T>;
  }

  /// Get the storage engine.
  StorageEngine get storage => _storage;

  /// Get the result of the last migration run (null if no migration was configured).
  MigrationResult? get lastMigrationResult => _lastMigrationResult;

  /// Dispose and clean up.
  Future<void> dispose() async {
    _repositories.clear();
    _schemas.clear();
    await _storage.close();
    _instance = null;
  }

  /// Reset for testing.
  static void resetForTesting() {
    _instance = null;
  }
}
