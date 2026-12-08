import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// تجزئة كلمات المرور بملح عشوائي قبل تخزينها.
///
/// الصيغة المحفوظة: `sha256$<salt>$<hash>` حيث يجري التجزئة على ثلاث
/// جولات من SHA-256 مربوطة بالملح. كلمات المرور القديمة (المخزّنة كنص
/// صريح) تبقى مقبولة وتُرقّى تلقائياً عند أول دخول ناجح.
class PasswordHash {
  PasswordHash._();

  static const String _prefix = 'sha256';
  static const int _rounds = 3;

  /// ملح عشوائي آمن (16 بايت) بترميز base64url.
  static String newSalt([Random? random]) {
    final rnd = random ?? Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return base64UrlEncode(bytes);
  }

  /// تجزئة كلمة المرور مع الملح — ثلاث جولات من SHA-256.
  static String hash(String password, String salt) {
    List<int> bytes = utf8.encode('$salt:$password');
    final saltBytes = utf8.encode(salt);
    for (var i = 0; i < _rounds; i++) {
      bytes = sha256.convert([...bytes, ...saltBytes]).bytes;
    }
    return base64UrlEncode(bytes);
  }

  /// يبني القيمة المحفوظة ل كلمة مرور جديدة.
  static String encode(String password, {String? salt}) {
    final s = (salt == null || salt.isEmpty) ? newSalt() : salt;
    return '$_prefix\$$s\$${hash(password, s)}';
  }

  /// هل القيمة المحفوظة مجزّأة (وليس نصاً صريحاً قديماً)؟
  static bool isHashed(String stored) => stored.startsWith('$_prefix\$');

  /// يتحقق من كلمة المرور مقابل القيمة المحفوظة.
  ///
  /// يعيد `ok` عند التطابق، و`legacy` = true إذا كان التخزين بنص صريح
  /// (يحتاج المُستدعي إلى ترقيته إلى صيغة مجزّأة).
  static PasswordCheck check(String password, String stored) {
    if (isHashed(stored)) {
      final parts = stored.split('\$');
      if (parts.length == 3) {
        final ok = _constantTimeEquals(hash(password, parts[1]), parts[2]);
        return PasswordCheck(ok, false);
      }
      // صيغة تالفة تبدأ بالبادئة بالخطأ — نعاملها كنص صريح.
    }
    final ok = _constantTimeEquals(password, stored);
    return PasswordCheck(ok, ok);
  }

  /// مقارنة بزمن ثابت تحمي من التوقيت الجانبي (ولو بسيطة).
  static bool _constantTimeEquals(String a, String b) {
    final ba = utf8.encode(a);
    final bb = utf8.encode(b);
    var diff = ba.length ^ bb.length;
    final n = max(ba.length, bb.length);
    for (var i = 0; i < n; i++) {
      diff |= (i < ba.length ? ba[i] : 0) ^ (i < bb.length ? bb[i] : 0);
    }
    return diff == 0;
  }
}

/// نتيجة التحقق من كلمة المرور.
class PasswordCheck {
  /// هل كلمة المرور صحيحة؟
  final bool ok;

  /// هل كانت مخزّنة كنص صريح (بحاجة إلى ترقية)؟
  final bool legacy;

  const PasswordCheck(this.ok, this.legacy);
}
