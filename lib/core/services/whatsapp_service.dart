import 'package:webview_windows/webview_windows.dart';

import '../storage/device_settings.dart';

/// يبقي واتساب ويب جاهزاً للفتح الفوري.
///
/// مع تفعيل «المزامنة في الخلفية» يُحمَّل المحرك عند تشغيل التطبيق ويبقى
/// حيّاً وإن أُغلقت اللوحة؛ وإلا يُحمَّل عند أول فتح ويُغلق عند الإغلاق.
class WhatsAppService {
  WhatsAppService._();

  static WebviewController? _controller;
  static bool _initializing = false;
  static String? lastError;

  static WebviewController? get controller => _controller;
  static bool get isReady => _controller != null;

  /// يضمن جهوزية المحرك (آمن استدعاؤه متزامناً من أكثر من مكان).
  static Future<WebviewController?> ensureReady() async {
    if (_controller != null) return _controller;
    while (_initializing) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (_controller != null) return _controller;
    }
    _initializing = true;
    try {
      final controller = WebviewController();
      await controller.initialize();
      await controller.setPopupWindowPolicy(
        WebviewPopupWindowPolicy.sameWindow,
      );
      await controller.loadUrl('https://web.whatsapp.com');
      _controller = controller;
      lastError = null;
    } catch (e) {
      lastError = '$e';
      try {
        _controller?.dispose();
      } catch (_) {}
      _controller = null;
    } finally {
      _initializing = false;
    }
    return _controller;
  }

  /// يبدأ المزامنة في الخلفية إن كانت مفعّلة (تُستدعى عند فتح الغلاف).
  static Future<void> preloadIfEnabled() async {
    final background = await DeviceSettings.whatsappBackground();
    if (background) {
      await ensureReady();
    }
  }

  /// يُغلق المحرك — يُستدعى عند إغلاق اللوحة إذا كانت المزامنة موقوفة.
  static Future<void> release() async {
    final controller = _controller;
    _controller = null;
    lastError = null;
    if (controller != null) {
      try {
        controller.dispose();
      } catch (_) {}
    }
  }
}
