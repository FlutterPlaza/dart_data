import 'package:sqlite3/sqlite3.dart';
import 'encryption_config.dart';

/// Thrown when the encryption key is invalid or the database cannot be decrypted.
class EncryptionKeyException implements Exception {
  final String message;
  final Object? cause;

  const EncryptionKeyException(this.message, {this.cause});

  @override
  String toString() {
    final c = cause != null ? ': $cause' : '';
    return 'EncryptionKeyException: $message$c';
  }
}

/// Thrown when key rotation fails.
class KeyRotationException implements Exception {
  final String message;
  final Object? cause;

  const KeyRotationException(this.message, {this.cause});

  @override
  String toString() {
    final c = cause != null ? ': $cause' : '';
    return 'KeyRotationException: $message$c';
  }
}

/// Executes SQLCipher PRAGMAs on a database.
///
/// Injectable for testing — tests can use a spy implementation that verifies
/// PRAGMA calls without requiring a SQLCipher-compiled sqlite3.
class EncryptionPragmaRunner {
  /// The PRAGMAs that were executed, for testing/inspection.
  final List<String> executedPragmas = [];

  /// Apply encryption configuration to an open database.
  ///
  /// This MUST be called immediately after opening the database,
  /// before any other statements.
  ///
  /// Throws [EncryptionKeyException] if the key is invalid.
  void applyEncryption(Database db, EncryptionConfig config) {
    // PRAGMA key must be the first statement after opening.
    final keyPragma = "PRAGMA key = '${_escapeKey(config.key)}'";
    _execute(db, keyPragma);

    if (config.kdfIterations != null) {
      _execute(db, 'PRAGMA kdf_iter = ${config.kdfIterations}');
    }

    if (config.pageSize != null) {
      _execute(db, 'PRAGMA cipher_page_size = ${config.pageSize!.bytes}');
    }

    // Validate the key by attempting to read from sqlite_master.
    _validateKey(db);
  }

  /// Rotate the encryption key.
  ///
  /// Throws [KeyRotationException] on failure.
  void rotateKey(Database db, EncryptionConfig newConfig) {
    try {
      final rekeyPragma = "PRAGMA rekey = '${_escapeKey(newConfig.key)}'";
      _execute(db, rekeyPragma);

      if (newConfig.kdfIterations != null) {
        _execute(db, 'PRAGMA kdf_iter = ${newConfig.kdfIterations}');
      }

      if (newConfig.pageSize != null) {
        _execute(db, 'PRAGMA cipher_page_size = ${newConfig.pageSize!.bytes}');
      }
    } catch (e) {
      if (e is KeyRotationException) rethrow;
      throw KeyRotationException('Failed to rotate encryption key', cause: e);
    }
  }

  /// Check if the database appears to be encrypted by testing if
  /// sqlite_master is readable.
  bool isEncrypted(Database db) {
    try {
      db.select('SELECT count(*) FROM sqlite_master');
      return false; // Readable without key = not encrypted.
    } catch (_) {
      return true; // Unreadable = likely encrypted.
    }
  }

  void _execute(Database db, String pragma) {
    executedPragmas.add(pragma);
    try {
      db.execute(pragma);
    } on SqliteException catch (e) {
      // Check for key-related errors.
      if (pragma.startsWith('PRAGMA key') ||
          pragma.startsWith('PRAGMA rekey')) {
        if (pragma.startsWith('PRAGMA rekey')) {
          throw KeyRotationException('Key rotation failed', cause: e);
        }
        throw EncryptionKeyException('Failed to set encryption key', cause: e);
      }
      rethrow;
    }
  }

  void _validateKey(Database db) {
    try {
      db.select('SELECT count(*) FROM sqlite_master');
    } catch (e) {
      throw EncryptionKeyException(
        'Invalid encryption key: database could not be decrypted',
        cause: e,
      );
    }
  }

  String _escapeKey(String key) => key.replaceAll("'", "''");
}

/// A spy implementation for testing that records calls without
/// executing real SQLCipher PRAGMAs.
class SpyEncryptionPragmaRunner extends EncryptionPragmaRunner {
  bool applyEncryptionCalled = false;
  bool rotateKeyCalled = false;
  bool shouldFailValidation = false;
  bool shouldFailRotation = false;
  EncryptionConfig? lastAppliedConfig;
  EncryptionConfig? lastRotatedConfig;

  @override
  void applyEncryption(Database db, EncryptionConfig config) {
    applyEncryptionCalled = true;
    lastAppliedConfig = config;
    executedPragmas.add("PRAGMA key = '***'");

    if (config.kdfIterations != null) {
      executedPragmas.add('PRAGMA kdf_iter = ${config.kdfIterations}');
    }
    if (config.pageSize != null) {
      executedPragmas.add(
        'PRAGMA cipher_page_size = ${config.pageSize!.bytes}',
      );
    }

    if (shouldFailValidation) {
      throw const EncryptionKeyException('Invalid key (spy)');
    }
  }

  @override
  void rotateKey(Database db, EncryptionConfig newConfig) {
    rotateKeyCalled = true;
    lastRotatedConfig = newConfig;
    executedPragmas.add("PRAGMA rekey = '***'");

    if (shouldFailRotation) {
      throw const KeyRotationException('Rotation failed (spy)');
    }
  }
}
