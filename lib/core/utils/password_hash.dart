import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// PBKDF2-HMAC-SHA256 password storage with random salt.
class PasswordHash {
  PasswordHash._();

  static const String _prefix = 'pbkdf2-sha256-v1';
  static const int _rounds = 600000;

  /// ملح عشوائي آمن (16 بايت) بترميز base64url.
  static String newSalt([Random? random]) {
    final rnd = random ?? Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return base64UrlEncode(bytes);
  }

  /// Derive a 256-bit key using PBKDF2-HMAC-SHA256.
  static String hash(String password, String salt) {
    final mac = Hmac(sha256, utf8.encode(password));
    var u = mac.convert([...base64Url.decode(salt), 0, 0, 0, 1]).bytes;
    final result = List<int>.of(u);
    for (var i = 1; i < _rounds; i++) {
      u = mac.convert(u).bytes;
      for (var j = 0; j < result.length; j++) {
        result[j] ^= u[j];
      }
    }
    return base64UrlEncode(result);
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
    if (!isHashed(stored)) return const PasswordCheck(false, false);
    final parts = stored.split('\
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
);
    if (parts.length != 3) return const PasswordCheck(false, false);
    try {
      if (base64Url.decode(parts[1]).length != 16 ||
          base64Url.decode(parts[2]).length != 32) {
        return const PasswordCheck(false, false);
      }
      return PasswordCheck(_constantTimeEquals(hash(password, parts[1]), parts[2]), false);
    } on FormatException {
      return const PasswordCheck(false, false);
    }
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
