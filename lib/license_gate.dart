import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

const _server = String.fromEnvironment('FINAXIS_SERVER');
const _public = String.fromEnvironment('FINAXIS_PUBLIC_KEY');
const _support = String.fromEnvironment('FINAXIS_SUPPORT');
const _licensed = bool.fromEnvironment('FINAXIS_LICENSED');
typedef _Json = Map<String, dynamic>;

class LicenseGate extends StatefulWidget {
  const LicenseGate({super.key, required this.child});
  final Widget child;
  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  final _code = TextEditingController();
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  String _device = '', _message = 'جارٍ التحقق من الترخيص…';
  bool _busy = true, _open = false, _ready = false, _configOk = false;
  late File _certificate, _pending, _trialFile;
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    if (kReleaseMode || _licensed || _server.isNotEmpty || _public.isNotEmpty) {
      _initialize();
    } else {
      _open = true; // Development builds before server provisioning.
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _client.close(force: true);
    _code.dispose();
    super.dispose();
  }

  void _show(String message, {bool busy = false, bool open = false}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _busy = busy;
      _open = open;
    });
  }

  /// إعدادات الخادم مضمّنة وصالحة — التحقق القوي (الشهادات والتجربة
  /// الموقّعة) ممكن؛ وإلا فالميزات المحلية هي المتاحة.
  bool get _serverConfigured {
    if (_server.isEmpty || _public.isEmpty) return false;
    try {
      final uri = Uri.parse(_server);
      return Platform.isWindows &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.origin == _server &&
          base64Url.decode(base64Url.normalize(_public)).length == 32;
    } catch (_) {
      return false;
    }
  }

  Future<_Json> _post(String path, _Json data) async {
    final request = await _client.postUrl(Uri.parse('$_server/v1/$path'));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode(data)));
    final response = await request.close();
    final body = jsonDecode(await response.transform(utf8.decoder).join()) as _Json;
    if (response.statusCode != 200) throw StateError(body['error'] as String);
    return body;
  }

  Future<_Json> _verify(_Json envelope, String kind) async {
    final payload = envelope['payload'] as String;
    final key = SimplePublicKey(base64Url.decode(base64Url.normalize(_public)),
        type: KeyPairType.ed25519);
    final ok = await Ed25519().verify(utf8.encode(payload),
        signature: Signature(base64Decode(envelope['signature'] as String), publicKey: key));
    if (!ok) throw const FormatException();
    final data = jsonDecode(payload) as _Json;
    if (data['product'] != 'FinAxis' || data['version'] != 1 ||
        data['deviceId'] != _device || data['kind'] != kind) {
      throw const FormatException();
    }
    return data;
  }

  Future<void> _initialize() async {
    _show('جارٍ التحقق من الترخيص…', busy: true);
    try {
      // معرّف الجهاز والملفات — عمل محلي لا يحتاج خادماً.
      final root = Platform.environment['SystemRoot']!;
      final result = await Process.run('$root\\\\System32\\\\reg.exe',
          ['query', r'HKLM\SOFTWARE\Microsoft\Cryptography', '/v', 'MachineGuid', '/reg:64'],
          stdoutEncoding: systemEncoding, stderrEncoding: systemEncoding);
      final guid = RegExp(r'[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}')
          .firstMatch(result.stdout as String)?.group(0);
      if (result.exitCode != 0 || guid == null) throw const FormatException();
      _device = hash.sha256.convert(utf8.encode('FinAxis:v1:${guid.toLowerCase()}')).toString();
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      _certificate = File('${dir.path}/finaxis-license.json');
      _pending = File('${dir.path}/finaxis-pending.json');
      _trialFile = File('${dir.path}/finaxis-local-trial.json');
      _ready = true;
      _configOk = _serverConfigured;

      if (await _certificate.exists()) {
        try {
          if (!_configOk) throw const FormatException();
          await _verify(jsonDecode(await _certificate.readAsString()) as _Json, 'lifetime');
          _show('', open: true);
          return;
        } catch (_) {
          if (!await _pending.exists()) {
            _show('تعذر التحقق من الشهادة لهذا الجهاز. يمكنك إدخال كود تفعيل جديد '
                'أو بدء التجربة المجانية، أو التواصل مع الدعم.');
            return;
          }
        }
      }
      if (await _pending.exists()) {
        await _waitForDecision();
        return;
      }
      _show(_configOk
          ? 'جرّب جميع الميزات لمدة 7 أيام أو فعّل نسختك الآن.'
          : 'إعدادات الترخيص غير مضمّنة في هذا البناء — يمكنك بدء تجربة محلية '
              'لمدة 7 أيام أو إدخال كود التفعيل.');
    } catch (_) {
      _show('تعذر قراءة معرّف الجهاز. يمكنك إعادة المحاولة أو التواصل مع الدعم.');
    }
  }

  Future<void> _trial() async {
    if (!_ready) {
      _show('جارٍ تجهيز معرّف الجهاز…', busy: true);
      await _initialize();
      if (!_ready) return;
    }
    // التجربة الموقّعة من الخادم هي الأساس عند توفر الإعدادات والاتصال.
    if (_configOk) {
      _show('جارٍ التحقق من الفترة التجريبية…', busy: true);
      try {
        final random = Random.secure();
        final nonce = hash.sha256.convert(List.generate(32, (_) => random.nextInt(256))).toString();
        final watch = Stopwatch()..start();
        final response = await _post('trial', {'deviceId': _device, 'nonce': nonce})
            .timeout(const Duration(seconds: 10));
        final data = await _verify(response, 'trial');
        final seconds = (data['expiresAt'] as int) - (data['now'] as int);
        final remaining = Duration(seconds: seconds) - watch.elapsed;
        if (data['nonce'] != nonce || seconds > 604800 || remaining <= Duration.zero) {
          throw const FormatException();
        }
        if (!mounted) return;
        _expiry?.cancel();
        _expiry = Timer(remaining, () => _show('انتهت التجربة المجانية. يرجى تفعيل النسخة.'));
        _show('', open: true);
        return;
      } on StateError catch (e) {
        if (e.message == 'trial_expired') {
          _show('انتهت التجربة المجانية. يرجى تفعيل النسخة.');
          return;
        }
        // غير ذلك (تعذّر الخادم) — نسقط إلى التجربة المحلية.
      } catch (_) {
        // شبكة أو تنسيق — نسقط إلى التجربة المحلية.
      }
    }
    await _localTrial();
  }

  /// تجربة محلية 7 أيام مرتبطة بالجهاز — تعمل دون اتصال حين لا تتوفّر
  /// إعدادات الخادم أو تعذّر الوصول إليه.
  Future<void> _localTrial() async {
    _show('جارٍ تجهيز الفترة التجريبية…', busy: true);
    try {
      int startMs;
      if (await _trialFile.exists()) {
        final data = jsonDecode(await _trialFile.readAsString()) as _Json;
        final s = data['start'] as int?;
        if (s == null ||
            data['device'] != _device ||
            data['tag'] != _trialTag(s)) {
          throw const FormatException();
        }
        startMs = s;
      } else {
        startMs = DateTime.now().millisecondsSinceEpoch;
        await _trialFile.writeAsString(jsonEncode({
          'start': startMs,
          'device': _device,
          'tag': _trialTag(startMs),
        }), flush: true);
      }
      final expires = DateTime.fromMillisecondsSinceEpoch(startMs)
          .add(const Duration(days: 7));
      final remaining = expires.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        _show('انتهت التجربة المجانية. يرجى تفعيل النسخة.');
        return;
      }
      if (!mounted) return;
      _expiry?.cancel();
      _expiry = Timer(remaining, () => _show('انتهت التجربة المجانية. يرجى تفعيل النسخة.'));
      _show('', open: true);
    } catch (_) {
      _show('تعذر تجهيز الفترة التجريبية. يمكنك إعادة المحاولة أو التواصل مع الدعم.');
    }
  }

  String _trialTag(int startMs) => hash.sha256
      .convert(utf8.encode('FinAxis:local-trial:v1:$_device:$startMs'))
      .toString();

  Future<void> _activate() async {
    _show('جارٍ إرسال الطلب…', busy: true);
    try {
      if (!_ready) {
        await _initialize();
        if (!_ready) return;
      }
      if (!_configOk) {
        _show('إعدادات الترخيص غير مضمّنة في هذا البناء — لا يمكن التحقق من '
            'الكود. أعد البناء مع إعدادات الخادم أو تواصل مع الدعم.');
        return;
      }
      if (await _pending.exists()) {
        await _waitForDecision();
        return;
      }
      final code = _code.text.trim().toUpperCase();
      if (!RegExp(r'^(?:[A-Z0-9]{4}-){4}[A-Z0-9]{4}$').hasMatch(code)) {
        _show('أدخل الكود كاملاً مع الشرطات.');
        return;
      }
      final data = await _post('activate', {'deviceId': _device, 'code': code})
          .timeout(const Duration(seconds: 12));
      await _pending.writeAsString(jsonEncode(data), flush: true);
      await _waitForDecision();
    } on StateError catch (e) {
      _show(e.message == 'unavailable' ? 'الكود غير متاح أو لديه طلب معلّق. '
          'يمكنك إلغاء الطلب المعلّق وإدخال كود آخر.' :
          'تعذر إرسال الطلب. يرجى المحاولة مجدداً.');
    } catch (_) {
      _show('تعذر إتمام الطلب. تحقق من الاتصال وأعد المحاولة.');
    }
  }

  /// إلغاء طلب تفعيل معلّق عالق — يسمح بإدخال كود جديد من البداية.
  Future<void> _discardPending() async {
    try {
      if (_ready && await _pending.exists()) await _pending.delete();
      _show('أُلغي الطلب المعلّق. أدخل كود التفعيل الجديد.');
    } catch (_) {
      _show('تعذر إلغاء الطلب المعلّق. أعد المحاولة.');
    }
  }

  Future<void> _waitForDecision() async {
    final watch = Stopwatch()..start();
    try {
      final data = jsonDecode(await _pending.readAsString()) as _Json;
      if (data['id'] is! String || (data['id'] as String).length != 36) {
        throw const FormatException();
      }
      while (mounted && watch.elapsed.inSeconds < 60) {
        _show('بانتظار الموافقة على الطلب ${(data['id'] as String).substring(0, 8)}…', busy: true);
        final result = await _post('status', {...data, 'deviceId': _device})
            .timeout(const Duration(seconds: 8));
        if (result['status'] == 'approved') {
          final cert = await _verify(result, 'lifetime');
          if (cert['requestId'] != data['id'] || cert['challenge'] != data['challenge']) {
            throw const FormatException();
          }
          final temp = File('${_certificate.path}.tmp');
          await temp.writeAsString(jsonEncode(result), flush: true);
          await temp.rename(_certificate.path);
          await _pending.delete();
          _expiry?.cancel();
          _show('', open: true);
          return;
        }
        if (result['status'] == 'rejected' || result['status'] == 'expired') {
          await _pending.delete();
          _show(result['status'] == 'rejected'
              ? 'رُفض طلب التفعيل. يمكنك إدخال كود آخر أو التواصل مع الدعم.'
              : 'انتهت المهلة. يمكنك إدخال كود جديد أو التواصل مع الدعم.');
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      _show('انتهت المهلة. يمكنك إلغاء الطلب المعلّق وإدخال كود جديد.');
    } on StateError catch (e) {
      if (e.message == 'unknown' && await _pending.exists()) await _pending.delete();
      _show('تعذر استلام النتيجة. يمكنك إعادة المحاولة أو إدخال كود جديد.');
    } catch (_) {
      _show('تعذر تأكيد التفعيل. أعد المحاولة لاسترجاع النتيجة أو أدخل كوداً جديداً.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_open) return widget.child;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xff126348)),
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(
        body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24),
          child: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('FinAxis', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
            const SizedBox(height: 24),
            Text(_message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            if (_busy) const LinearProgressIndicator()
            else ...[
              // دائماً خيارات: إدخال الكود، التجربة، إعادة المحاولة، وإلغاء
              // الطلب المعلّق — لا طريق مسدود.
              TextField(controller: _code, textDirection: TextDirection.ltr,
                decoration: const InputDecoration(labelText: 'كود التفعيل',
                  hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              FilledButton(onPressed: _activate,
                  child: const Text('تفعيل النسخة أو استرجاع النتيجة')),
              TextButton(onPressed: _trial,
                  child: const Text('بدء التجربة المجانية (7 أيام) أو متابعتها')),
              TextButton(onPressed: _initialize,
                  child: const Text('إعادة المحاولة')),
              TextButton(onPressed: _discardPending,
                  child: const Text('إلغاء الطلب المعلّق وإدخال كود جديد')),
            ],
            if (_support.isNotEmpty) SelectableText('الدعم الفني  $_support'),
          ])),
        )),
      )),
    );
  }
}
