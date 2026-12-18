import 'dart:io';

/// Runtime Telegram configuration. Never commit bot credentials.
class TelegramConfig {
  TelegramConfig._();

  /// الرابط المباشر للبوت (يُعرض في الإعدادات مع رمز QR).
  static const String botLink = 'https://t.me/tema_notifications_bot';

  /// صورة رمز QR للبوت داخل مجلد الأصول.
  static const String qrAsset = 'assets/qrt.png';

  /// رسالة البوت التلقائية عند /start — {chatId} يُستبدل برقم المحادثة.
  static const String linkCodeMessage =
      'رمز الربط الخاص بك هو: {chatId}';

  static String get botToken => (Platform.environment['FINAXIS_TELEGRAM_BOT_TOKEN'] ?? '').trim();
}
