import 'dart:convert';

/// إعدادات بوت تيليغرام المدمجة في التطبيق.
///
/// رمز البوت مخزَّن مشفَّراً (XOR + base64url) داخل الكود بدل النص الصريح،
/// ويُفكَّ تشفيره عند الاستخدام فقط. هذه طبقة حجب لا تشفير حقيقي — من
/// يملك ملف التطبيق يستطيع استخراجه — لكنها تحمي من النسخ العرضي.
///
/// رمز الربط (معرّف المحادثة) لا يُطلب من المستخدم إطلاقاً: البوت يرسله
/// تلقائياً عند كتابة /start، ويُدخله المستخدم في التطبيق كـ «رمز تحقق».
class TelegramConfig {
  TelegramConfig._();

  /// الرابط المباشر للبوت (يُعرض في الإعدادات مع رمز QR).
  static const String botLink = 'https://t.me/tema_notifications_bot';

  /// صورة رمز QR للبوت داخل مجلد الأصول.
  static const String qrAsset = 'assets/qrt.png';

  /// رسالة البوت التلقائية عند /start — {chatId} يُستبدل برقم المحادثة.
  static const String linkCodeMessage =
      'رمز الربط الخاص بك هو: {chatId}';

  static const List<int> _xorKey = [
    0x74, 0x69, 0x6D, 0x61, 0x2D, 0x6F, 0x6E, 0x65, 0x2D, 0x73, 0x65, 0x63,
  ];

  static const String _obfuscatedToken =
      'TFFdVBVeWFwURl8iNSFYKng-PCtsGgNXQiYUDV1WCxReAzpXQwYsLWIaWDZXEA==';

  static String? _cached;

  /// رمز البوت بعد فك التشفير (يُفكَّ مرة واحدة ويُخزَّن في الذاكرة).
  static String get botToken {
    final cached = _cached;
    if (cached != null) return cached;
    final bytes = base64Url.decode(_obfuscatedToken);
    final decoded = StringBuffer();
    for (var i = 0; i < bytes.length; i++) {
      decoded.writeCharCode(bytes[i] ^ _xorKey[i % _xorKey.length]);
    }
    return _cached = decoded.toString();
  }
}
