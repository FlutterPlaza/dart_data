/// Page size options for SQLCipher encryption.
enum CipherPageSize {
  /// 1024 bytes — smallest, more overhead.
  size1024(1024),

  /// 4096 bytes — SQLCipher default.
  size4096(4096),

  /// 8192 bytes — good balance.
  size8192(8192),

  /// 16384 bytes — best for large databases.
  size16384(16384);

  final int bytes;
  const CipherPageSize(this.bytes);
}

/// Configuration for SQLCipher database encryption.
///
/// The encryption key must be provided by the caller. Key management
/// (e.g. platform keychain storage) is outside the scope of this library.
class EncryptionConfig {
  /// The encryption key (passphrase).
  /// Must not be empty.
  final String key;

  /// Number of PBKDF2 iterations for key derivation.
  /// Higher = slower but more secure. SQLCipher default is 256000.
  /// Set to null to use SQLCipher's default.
  final int? kdfIterations;

  /// Cipher page size. Set to null to use SQLCipher's default (4096).
  final CipherPageSize? pageSize;

  /// Creates an encryption configuration.
  ///
  /// Throws [ArgumentError] if [key] is empty.
  EncryptionConfig({required this.key, this.kdfIterations, this.pageSize}) {
    if (key.isEmpty) {
      throw ArgumentError.value(key, 'key', 'Encryption key must not be empty');
    }
    if (kdfIterations != null && kdfIterations! <= 0) {
      throw ArgumentError.value(
        kdfIterations,
        'kdfIterations',
        'KDF iterations must be positive',
      );
    }
  }

  /// Creates a copy with the given fields replaced.
  EncryptionConfig copyWith({
    String? key,
    int? kdfIterations,
    CipherPageSize? pageSize,
  }) {
    return EncryptionConfig(
      key: key ?? this.key,
      kdfIterations: kdfIterations ?? this.kdfIterations,
      pageSize: pageSize ?? this.pageSize,
    );
  }

  @override
  String toString() =>
      'EncryptionConfig(key: ***, kdf: $kdfIterations, pageSize: $pageSize)';
}
