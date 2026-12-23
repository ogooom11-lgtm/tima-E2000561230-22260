import 'dart:convert';
import 'dart:io';

enum DatabaseFileFormat { missing, plaintextSqlite, unknown }

/// Read-only preflight. An unknown header is NOT proof of encryption.
class DatabaseEncryptionGuard {
  static Future<DatabaseFileFormat> inspect(File file) async {
    if (!await file.exists()) return DatabaseFileFormat.missing;
    final handle = await file.open(mode: FileMode.read);
    try {
      final header = await handle.read(16);
      final expected = ascii.encode('SQLite format 3\x00');
      if (header.length == expected.length) {
        var matches = true;
        for (var i = 0; i < expected.length; i++) {
          if (header[i] != expected[i]) matches = false;
        }
        if (matches) return DatabaseFileFormat.plaintextSqlite;
      }
      return DatabaseFileFormat.unknown;
    } finally {
      await handle.close();
    }
  }

  /// Ordinary SQLite silently ignores unknown pragmas. Require a real
  /// SQLCipher version before attempting to apply any encryption key.
  static void requireCipherVersion(String? version) {
    if (version == null ||
        !RegExp(r'^4\.\d+\.\d+(?:\s|$)').hasMatch(version.trim())) {
      throw StateError('Supported SQLCipher 4 runtime required');
    }
  }
}
