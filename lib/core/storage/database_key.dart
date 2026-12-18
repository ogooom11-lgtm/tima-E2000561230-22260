import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../services/windows_data_protection.dart';

class DatabaseKey {
  /// Never regenerate a missing key for an existing encrypted database.
  static Future<Uint8List> loadOrCreate({required File encryptedDatabase}) async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, 'finaxis_database_key.dpapi'));
    if (await file.exists()) {
      final key = WindowsDataProtection.unprotect(await file.readAsBytes());
      if (key.length != 32) throw StateError('Invalid database key');
      return key;
    }
    if (await encryptedDatabase.exists()) {
      throw StateError('Database key missing; recovery required');
    }
    final random = Random.secure();
    final key = Uint8List.fromList(List<int>.generate(32, (_) => random.nextInt(256)));
    final protected = WindowsDataProtection.protect(key);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(protected, flush: true);
    await temporary.rename(file.path);
    return key;
  }
}
