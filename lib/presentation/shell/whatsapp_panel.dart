import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../widgets/app_ui.dart';

/// لوحة واتساب ويب — تشغل نصف الشاشة (يميناً أو يساراً حسب اختيار
/// المستخدم) بينما يبقى التطبيق يعمل بشكل طبيعي في النصف الآخر.
class WhatsAppPanel extends StatefulWidget {
  /// هل اللوحة معروضة على يمين الشاشة؟ (false = يسار).
  final bool onRight;

  final VoidCallback onClose;
  final VoidCallback onToggleSide;

  const WhatsAppPanel({
    super.key,
    required this.onRight,
    required this.onClose,
    required this.onToggleSide,
  });

  @override
  State<WhatsAppPanel> createState() => _WhatsAppPanelState();
}

class _WhatsAppPanelState extends State<WhatsAppPanel> {
  WebviewController? _controller;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final controller = WebviewController();
      await controller.initialize();
      await controller.setPopupWindowPolicy(
        WebviewPopupWindowPolicy.sameWindow,
      );
      await controller.loadUrl('https://web.whatsapp.com');
      if (!mounted) {
        controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = Platform.isWindows
            ? 'تعذّر تشغيل واتساب ويب — تأكد من تثبيت WebView2 Runtime من مايكروسوفت.'
            : 'لوحة واتساب ويب متاحة على نظام ويندوز فقط.';
      });
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _openInBrowser() {
    if (!Platform.isWindows) return;
    // يفتح الرابط في المتصفح الافتراضي على ويندوز.
    Process.run('cmd', ['/c', 'start', '', 'https://web.whatsapp.com']);
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppUi.isDark(context);

    return Container(
      decoration: BoxDecoration(
        color: dark ? AppColors.darkBackground : AppColors.lightBackground,
        border: BorderDirectional(
          start: widget.onRight
              ? BorderSide(color: AppUi.borderStrong(context))
              : BorderSide.none,
          end: widget.onRight
              ? BorderSide.none
              : BorderSide(color: AppUi.borderStrong(context)),
        ),
      ),
      child: Column(
        children: [
          // ---- شريط اللوحة العلوي ----
          Container(
            height: AppDims.titleBarHeight,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: dark ? AppColors.darkTitleBar : AppColors.lightTitleBar,
              border: Border(
                bottom: BorderSide(color: AppUi.border(context)),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: const Color(0xFF25D366).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(AppDims.radiusSm),
                  ),
                  child: const Icon(
                    Icons.chat_rounded,
                    size: 17,
                    color: Color(0xFF25D366),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'واتساب ويب',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppUi.textPrimary(context),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: widget.onRight
                      ? 'نقل اللوحة إلى اليسار'
                      : 'نقل اللوحة إلى اليمين',
                  onPressed: widget.onToggleSide,
                  icon: Icon(
                    widget.onRight
                        ? Icons.switch_left_rounded
                        : Icons.switch_right_rounded,
                    size: 19,
                  ),
                ),
                IconButton(
                  tooltip: 'إعادة التحميل',
                  onPressed: _controller == null
                      ? null
                      : () => _controller!.loadUrl('https://web.whatsapp.com'),
                  icon: const Icon(Icons.refresh_rounded, size: 19),
                ),
                IconButton(
                  tooltip: 'إغلاق اللوحة',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded, size: 19),
                ),
              ],
            ),
          ),
          // ---- المحتوى ----
          Expanded(
            child: _loading
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('جارٍ فتح واتساب ويب…'),
                      ],
                    ),
                  )
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.desktop_windows_outlined,
                            size: 42,
                            color: AppUi.textSecondary(context),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: AppUi.textSecondary(context),
                            ),
                          ),
                          if (Platform.isWindows) ...[
                            const SizedBox(height: 14),
                            OutlinedButton.icon(
                              onPressed: _openInBrowser,
                              icon: const Icon(Icons.open_in_new_rounded),
                              label: const Text('فتح في المتصفح'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : Webview(_controller!),
          ),
        ],
      ),
    );
  }
}
