import 'dart:convert';
import 'dart:io';

class SupportTelegramService {
  final String token;
  final String chatId;
  SupportTelegramService({required this.token, required this.chatId});

  Future<int> sendText(String message) async {
    if (token.trim().isEmpty || chatId.trim().isEmpty) {
      throw StateError('لم يتم إعداد اتصال الدعم الفني');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(Uri.https('api.telegram.org', '/bot$token/sendMessage'));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'chat_id': chatId, 'text': message}));
      final response = await request.close().timeout(const Duration(seconds: 30));
      final body = jsonDecode(await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 30)));
      if (response.statusCode != 200 || body is! Map || body['ok'] != true) {
        throw StateError('تعذر إرسال طلب الدعم');
      }
      return body['result']['message_id'] as int;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> sendAttachment(File file, {required int replyTo}) async {
    if (token.trim().isEmpty || chatId.trim().isEmpty) {
      throw StateError('لم يتم إعداد اتصال الدعم الفني');
    }
    final length = await file.length();
    if (length > 49 * 1024 * 1024) throw StateError('حجم الملف كبير');
    final name = file.uri.pathSegments.last.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final boundary = 'FinAxis${DateTime.now().microsecondsSinceEpoch}';
    final prefix = utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="chat_id"\r\n\r\n$chatId\r\n--$boundary\r\nContent-Disposition: form-data; name="reply_to_message_id"\r\n\r\n$replyTo\r\n--$boundary\r\nContent-Disposition: form-data; name="document"; filename="$name"\r\nContent-Type: application/octet-stream\r\n\r\n');
    final suffix = utf8.encode('\r\n--$boundary--\r\n');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(Uri.https('api.telegram.org', '/bot$token/sendDocument'));
      request.headers.set(HttpHeaders.contentTypeHeader, 'multipart/form-data; boundary=$boundary');
      request.contentLength = prefix.length + length + suffix.length;
      request.add(prefix);
      await request.addStream(file.openRead()).timeout(const Duration(minutes: 3));
      request.add(suffix);
      final response = await request.close().timeout(const Duration(minutes: 3));
      final body = jsonDecode(await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 30)));
      if (response.statusCode != 200 || body is! Map || body['ok'] != true) {
        throw StateError('تعذر إرسال المرفق');
      }
    } finally {
      client.close(force: true);
    }
  }
}
