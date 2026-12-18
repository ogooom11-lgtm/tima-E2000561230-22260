import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../storage/device_settings.dart';
import 'telegram_config.dart';

/// إشعارات تيليغرام الاختيارية — تفشل بصمت حتى لا تعطّل العمل المحلي.
///
/// رمز البوت مدمج مشفَّراً في `TelegramConfig`، ورقم المحادثة يُحفظ بعد
/// إدخال «رمز التحقق» الذي يرسله البوت تلقائياً عند كتابة /start.
class TelegramNotifier {
  /// هل الربط مكتمل؟ (رمز البوت مدمج دائماً — يكفي وجود معرّف المحادثة).
  static Future<bool> isConfigured() async {
    return (await DeviceSettings.telegramChatId()) != null;
  }

  /// يتحقق من رمز التحقق (وهو رقم المحادثة الذي أرسله البوت) ويحفظه
  /// للربط. يعيد true عند نجاح الربط وإرسال رسالة تأكيد.
  ///
  /// القيمة لا تُعرض في الواجهة أبداً — تُحفظ مباشرة في الإعدادات.
  static Future<bool> linkWithCode(String code) async {
    final chatId = code.trim();
    // رقم المحادثة في تيليغرام رصيد صحيح (قد يكون سالباً للمجموعات).
    if (chatId.isEmpty || int.tryParse(chatId) == null) return false;
    await DeviceSettings.saveTelegramConfig(
      token: TelegramConfig.botToken,
      chatId: chatId,
    );
    final sent = await _sendTo(chatId, '✅ تم ربط تطبيق رصين المالي بنجاح');
    return sent;
  }

  /// يرسل رسالة نصية إلى المحادثة المرتبطة.
  static Future<void> sendText(String text) async {
    final chatId = await DeviceSettings.telegramChatId();
    if (chatId == null) return;
    await _sendTo(chatId, text);
  }

  /// إشعار إنشاء حساب/مكتب — يُرسل للمحادثة المرتبطة إن وُجدت.
  static Future<void> officeCreated(String officeName) async {
    await sendText('تم إنشاء حساب $officeName');
  }

  /// يرسل ملف النسخة الاحتياطية إلى المحادثة المرتبطة.
  static Future<bool> sendBackupFile(
    File file, {
    required String caption,
  }) async {
    HttpClient? client;
    try {
      final chatId = await DeviceSettings.telegramChatId();
      if (chatId == null || !await file.exists()) return false;

      client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      final request = await client.postUrl(
        Uri.https(
          'api.telegram.org',
          '/bot${TelegramConfig.botToken}/sendDocument',
        ),
      );
      final boundary = 'tima_${DateTime.now().microsecondsSinceEpoch}';
      request.headers.contentType = ContentType(
        'multipart',
        'form-data',
        parameters: {'boundary': boundary},
      );

      void addField(String name, String value) {
        request.write('--$boundary\r\n');
        request.write('Content-Disposition: form-data; name="$name"\r\n\r\n');
        request.write('$value\r\n');
      }

      addField('chat_id', chatId);
      addField('caption', caption);
      final safeName = file.uri.pathSegments.isEmpty
          ? 'tima_backup.dat'
          : file.uri.pathSegments.last.replaceAll('"', '');
      request.write('--$boundary\r\n');
      request.write(
        'Content-Disposition: form-data; name="document"; filename="$safeName"\r\n',
      );
      request.write('Content-Type: application/octet-stream\r\n\r\n');
      await request.addStream(file.openRead());
      request.write('\r\n--$boundary--\r\n');

      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      await response.drain<void>();
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client?.close(force: true);
    }
  }

  /// إرسال رسالة لمحادثة محددة — يُستخدم في ربط الحساب وإرسال رمز الربط.
  static Future<bool> _sendTo(String chatId, String text) async {
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
      final uri = Uri.https(
        'api.telegram.org',
        '/bot${TelegramConfig.botToken}/sendMessage',
        <String, String>{'chat_id': chatId, 'text': text},
      );
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(const Duration(seconds: 6));
      await response.drain<void>();
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client?.close(force: true);
    }
  }

  /// إرسال رمز الربط تلقائياً إلى محادثة البوت (تُستدعى من دماغ البوت).
  static Future<bool> sendLinkCode(String chatId) {
    final message = TelegramConfig.linkCodeMessage.replaceAll(
      '{chatId}',
      chatId,
    );
    return _sendTo(chatId, message);
  }
}

/// «دماغ» البوت: يعمل داخل التطبيق طوال فترة تشغيله.
///
/// يستمع إلى رسائل البوت عبر getUpdates، وعند وصول أي رسالة (مثل /start)
/// يرسل تلقائياً «رمز الربط الخاص بك هو: رقم المحادثة» — دون أي ظهور
/// في واجهة التطبيق.
class TelegramBotBrain {
  TelegramBotBrain._();

  static Timer? _timer;
  static int _offset = 0;
  static bool _busy = false;
  static HttpClient? _pollClient;
  static int _generation = 0;

  /// يبدأ الاستماع (مرة واحدة). لا يرمي أبداً — الإشعارات اختيارية.
  static void start() {
    if (_timer != null || TelegramConfig.botToken.isEmpty) return;
    _generation++;
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
    unawaited(_poll());
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _generation++;
    _pollClient?.close(force: true);
  }

  static Future<void> _poll() async {
    if (_busy || _timer == null) return;
    final generation = _generation;
    _busy = true;
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
      _pollClient = client;
      final uri = Uri.https(
        'api.telegram.org',
        '/bot${TelegramConfig.botToken}/getUpdates',
        <String, String>{
          if (_offset > 0) 'offset': '$_offset',
          'timeout': '2',
        },
      );
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(const Duration(seconds: 6));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) return;

      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return;
      final result = decoded['result'];
      if (result is! List) return;

      for (final update in result) {
        if (_timer == null || generation != _generation) return;
        if (update is! Map<String, dynamic>) continue;
        final updateId = update['update_id'];
        if (updateId is int && updateId >= _offset) _offset = updateId + 1;

        final message = update['message'];
        if (message is! Map<String, dynamic>) continue;
        final chat = message['chat'];
        final chatId = chat is Map<String, dynamic> ? chat['id'] : null;
        if (chatId == null || message['text'] != '/start') continue;

        // رد تلقائي برمز الربط على أي رسالة (مثل /start) — بصمت.
        await TelegramNotifier.sendLinkCode('$chatId');
      }
    } catch (_) {
      // البوت اختياري: نتجاهل كل الأخطاء بصمت.
    } finally {
      client?.close(force: true);
      _pollClient = null;
      _busy = false;
    }
  }
}
