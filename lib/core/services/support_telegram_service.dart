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
}
