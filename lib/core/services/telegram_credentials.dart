import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'windows_data_protection.dart';

class TelegramCredentials {
  static String notificationToken = '';
  static String supportToken = '';

  static Future<void> initialize() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    notificationToken = await _load(dir, 'notifications', 'FINAXIS_TELEGRAM_BOT_TOKEN');
    supportToken = await _load(dir, 'support', 'FINAXIS_SUPPORT_BOT_TOKEN');
  }

  static Future<String> _load(Directory dir, String name, String environmentKey) async {
    final file = File(p.join(dir.path, 'finaxis_${name}_credential.dpapi'));
    try {
      final supplied = (Platform.environment[environmentKey] ?? '').trim();
      if (supplied.isNotEmpty) {
        final encrypted = WindowsDataProtection.protect(Uint8List.fromList(utf8.encode(supplied)));
        await file.writeAsBytes(encrypted, flush: true);
        return supplied;
      }
      if (!await file.exists()) return '';
      return utf8.decode(WindowsDataProtection.unprotect(await file.readAsBytes())).trim();
    } catch (_) {
      return '';
    }
  }
}
