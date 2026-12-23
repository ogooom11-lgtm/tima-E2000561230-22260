import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

/// Must run before any SQLite connection is opened.
class SqlCipherWindows {
  static void initialize() {
    if (!Platform.isWindows) {
      throw UnsupportedError('FinAxis encrypted storage requires Windows');
    }
    final dir = p.dirname(Platform.resolvedExecutable);
    open.overrideFor(OperatingSystem.windows, () {
      for (final name in ['sqlcipher.dll', 'sqlite3.dll']) {
        final dll = p.join(dir, name);
        if (File(dll).existsSync()) return DynamicLibrary.open(dll);
      }
      // Flutter tests may load the bundled native library through PATH.
      return DynamicLibrary.open('sqlite3.dll');
    });
  }

  /// Call before reading or writing any schema data.
  static void configure(Database db, List<int> key) {
    if (key.length != 32 || key.any((byte) => byte < 0 || byte > 255)) {
      throw StateError('Invalid database encryption key');
    }
    final version = db.select('PRAGMA cipher_version');
    if (version.isEmpty || version.first.values.first.toString().isEmpty) {
      throw StateError('SQLCipher is required; plaintext storage is forbidden');
    }
    final hex = key.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    db.execute("PRAGMA key = \"x'$hex'\"");
    // Force a schema read to detect an incorrect key before use.
    db.select('SELECT count(*) FROM sqlite_master');
  }
}
