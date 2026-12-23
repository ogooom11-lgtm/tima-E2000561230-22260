import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/services/telegram_notifier.dart';
import '../../../core/services/whatsapp_service.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/storage/device_settings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/cash_alerts.dart';
import '../../../core/utils/cashbox_balance.dart';
import '../../../core/utils/win_cursor.dart';
import '../records/transaction_row.dart';
import '../records/tx_shared.dart';
import '../../shell/shell_scope.dart';
import '../../shell/whatsapp_panel.dart';
import '../../shell/windows_sidebar.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/quick_action_rail.dart';
import '../../../core/services/app_sound.dart';
import '../cashbox/cashbox_page.dart';
import '../cashbox/currency_detail_page.dart';
import '../cashbox/currency_editor_page.dart';
import '../records/import_pending_page.dart';
import '../records/pending_records_page.dart';
import '../records/reconciliation_page.dart';
import '../records/records_page.dart';
import '../reports/daily_report_page.dart';
import '../settings/settings_page.dart';
import '../settings/support_page.dart';
import '../setup/office_setup_page.dart';
import '../transactions/add_delivery_page.dart';
import '../transactions/add_exchange_page.dart';
import '../transactions/add_receive_page.dart';
import '../transactions/add_sent_page.dart';

/// غلاف التطبيق الرئيسي على ويندوز:
/// شريط جانبي ثابت + شريط عنوان علوي + منطقة محتوى بملاحة مستقلة.
class HomePage extends StatefulWidget {
  final AppDatabase db;
  final User user;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  const HomePage({
    super.key,
    required this.db,
    required this.user,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final _navigatorKey = GlobalKey<NavigatorState>();
  String _currentRoute = '/dashboard';
  String _selectedRoute = '/dashboard';
  int _refreshToken = 0;
  bool _sidebarCollapsed = false;

  // ---- التحديث التلقائي وتنبيهات الصندوق ----
  Timer? _autoTimer;
  Timer? _hoverWatchdog;
  List<CashAlert> _activeAlerts = [];
  final Set<String> _notifiedAlertKeys = {};
  bool _checkingAlerts = false;

  // ---- لوحة واتساب ويب (نصف الشاشة) ----
  bool _whatsOpen = false;
  String _whatsSide = 'right';
  double _whatsBase = 550; // العرض الأساسي المحفوظ (بكسل)
  double _bodyWidth = 0; // عرض جسم النافذة — لحساب جهتي الفاصل
  bool _draggingSplit = false; // سحب يدوي جارٍ — يوقف أثر المرور
  bool _whatsBackground = true;
  bool _whatsHover = true;
  bool _whatsHovered = false; // المؤشر على شريط المرور الخاص بالواتساب
  bool _appHovered = false; // المؤشر على شريط المرور الخاص بالتطبيق
  bool _sidebarCollapsedPrev = false;

  /// محرك سلس لعرض اللوحة — السحب يضبط القيمة مباشرة، والمرور يحرّكها
  /// بنعومة، فلا تتلعثم الحركة ولا يُعاد بناء التطبيق كله مع كل إطار.
  late final AnimationController _splitController;

  /// عرض الفاصل بين اللوحة وبقية الشاشة (مقبض مركزي + شريطا مرور).
  static const double _kWhatsDivider = _SplitHoverDivider.width;

  @override
  void initState() {
    super.initState();
    _splitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      lowerBound: 220,
      upperBound: 2000,
      value: 550,
    );
    DeviceSettings.whatsappSide().then((side) {
      if (mounted) setState(() => _whatsSide = side);
    });
    DeviceSettings.whatsappWidth().then((w) {
      _whatsBase = w;
      if (mounted) _splitController.value = w;
    });
    DeviceSettings.whatsappBackground().then((v) {
      if (mounted) setState(() => _whatsBackground = v);
    });
    DeviceSettings.whatsappHoverExpand().then((v) {
      if (mounted) setState(() => _whatsHover = v);
    });
    // مزامنة واتساب في الخلفية: يُحمَّل عند التشغيل ليبقى جاهزاً دائماً.
    WhatsAppService.preloadIfEnabled();
    WidgetsBinding.instance.addObserver(this);
    _autoTimer =
        Timer.periodic(const Duration(seconds: 30), (_) => _autoRefresh());
    // رصد المؤشر: نافذة ويبفيو الأصلية تبتلع أحداث الفأرة داخل اللوحة،
    // فلا تصل إشارات الخروج لـ Flutter — نفحص الموضع العالمي دوريّاً.
    _hoverWatchdog = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (!_whatsOpen || !_whatsHover || _draggingSplit) return;
      // موضع المؤشر عالمياً: يغطي صمت الأحداث فوق الويبفيو ويكشف
      // الخروج من النافذة — null = خارج، وإلا فحدّد الجهة من الإحداثي.
      final x = cursorXInWindow();
      if (x == null) {
        _resetWhatsHover();
      } else {
        _updateSplitHover(x);
      }
    });
    Future.delayed(const Duration(seconds: 2), _checkAlerts);
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _hoverWatchdog?.cancel();
    _splitController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // عند العودة للتطبيق: تحديث فوري + فحص التنبيهات.
    if (state == AppLifecycleState.resumed) {
      _autoRefresh();
    } else {
      // إخفاء/تعتيم النافذة: أوقف توسّع المرور فوراً.
      _resetWhatsHover();
    }
  }

  /// توقّف أثر المرور وأعد اللوحة لعرضها الأساسي.
  void _resetWhatsHover() {
    if (!mounted) return;
    if (!_whatsHovered && !_appHovered) return;
    _whatsHovered = false;
    _appHovered = false;
    _applySplitTarget();
  }

  /// تحديث تلقائي: يفحص تنبيهات الصندوق (واللوحة تحدّث نفسها بهدوء).
  void _autoRefresh() {
    if (!mounted) return;
    _checkAlerts();
  }

  /// يفحص الأرصدة والفئات مقابل حدود التنبيه المحفوظة بالإعدادات.
  Future<void> _checkAlerts() async {
    if (_checkingAlerts) return;
    _checkingAlerts = true;
    try {
      final enabled = await DeviceSettings.alertsEnabled();
      if (!enabled) {
        if (mounted && _activeAlerts.isNotEmpty) {
          setState(() => _activeAlerts = []);
        }
        return;
      }
      // التقييم الموحّد: سالب / منخفض / مخاطر المعلّقات / فئة نافدة
      // (الفئات النافدة تُحسب فقط عند تفعيل نظام الفئات).
      final balances = await CashboxBalanceCalculator.calculate(widget.db);
      final alerts = await CashAlerts.evaluate(widget.db, balances);

      final fresh = alerts
          .where((a) => !_notifiedAlertKeys.contains(a.key))
          .toList();
      if (fresh.isNotEmpty && mounted) {
        for (final a in fresh) {
          _notifiedAlertKeys.add(a.key);
        }
        AppSound.play(TimaSound.alert);
        final first = fresh.first;
        final more = fresh.length > 1 ? '  (+${fresh.length - 1} تنبيه آخر)' : '';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('⚠️ ${first.title}: ${first.message}$more'),
              backgroundColor: first.severe ? AppColors.error : AppColors.warning,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 6),
            ),
          );
        final viaTg = await DeviceSettings.alertViaTelegram();
        if (viaTg && await TelegramNotifier.isConfigured()) {
          final lines =
              fresh.map((a) => '• ${a.title}: ${a.message}').join('\n');
          await TelegramNotifier.sendText(
            '⚠️ تنبيه صندوق — ${widget.user.branch}\n$lines',
          );
        }
      }
      if (mounted) setState(() => _activeAlerts = alerts);
    } catch (e) {
      debugPrint('alert check error: $e');
    } finally {
      _checkingAlerts = false;
    }
  }

  // ---- لوحة واتساب ويب ----

  void _toggleWhats() {
    setState(() {
      _whatsOpen = !_whatsOpen;
      if (_whatsOpen) {
        // عند فتح النافذتين جنباً إلى جنب تُطوى القائمة تلقائياً.
        _sidebarCollapsedPrev = _sidebarCollapsed;
        _sidebarCollapsed = true;
      } else {
        _sidebarCollapsed = _sidebarCollapsedPrev;
        _whatsHovered = false;
        _appHovered = false;
      }
    });
    if (!_whatsOpen) {
      _applySplitTarget();
      // بلا مزامنة خلفية: يُغلق المحرك عند إغلاق اللوحة.
      if (!_whatsBackground) WhatsAppService.release();
    }
  }

  void _setWhatsSide(String side) {
    setState(() => _whatsSide = side);
    DeviceSettings.saveWhatsappSide(side);
  }

  void _saveWhatsFactor() {
    DeviceSettings.saveWhatsappWidth(_whatsBase);
  }

  /// العرض الفعلي المعروض للوحة — نفس قصّ البناء، حتى يبقى حساب مركز
  /// الفاصل مطابقاً للواقع البصري دائماً.
  double _panelDisplayWidth() {
    final sidebarW = _sidebarCollapsed
        ? AppDims.sidebarCollapsedWidth
        : AppDims.sidebarWidth;
    final avail = (_bodyWidth - sidebarW - _kWhatsDivider)
        .clamp(480.0, double.infinity)
        .toDouble();
    const minW = 320.0;
    final maxW = avail - 340 > minW ? avail - 340 : minW;
    return _splitController.value.clamp(minW, maxW).toDouble();
  }

  /// يتبع المؤشر أفقياً ويحدّد جهة الفاصل — القائمة الجانبية جزء من جهة
  /// التطبيق فتُحسب معه، فلا توجد مساحة ميتة تُغيّر التقسيم بلا حساب.
  void _updateSplitHover(double dx) {
    if (!_whatsOpen || !_whatsHover || _draggingSplit) return;
    if (_bodyWidth <= 0) return;
    final panelW = _panelDisplayWidth();
    final panelVisualRight = _whatsSide == 'right';
    final center = panelVisualRight
        ? _bodyWidth - panelW - _kWhatsDivider / 2
        : panelW + _kWhatsDivider / 2;
    final overWhats = panelVisualRight ? dx > center : dx < center;
    if (_whatsHovered == overWhats && _appHovered == !overWhats) return;
    _whatsHovered = overWhats;
    _appHovered = !overWhats;
    _applySplitTarget();
  }

  /// يحسب العرض الهدف ويحرّك المحرك إليه بسلاسة.
  ///
  /// المرور يُبدّل الحصص: الجانب الذي عليه المؤشر يأخذ الحصة الأكبر من
  /// المساحة والجانب الآخر الأصغر — كأن تكون ٧٠/٣٠ ثم تبادلتا.
  void _applySplitTarget() {
    final area = _bodyWidth - _kWhatsDivider; // اللوحة + جانب التطبيق
    if (area <= 0) return;
    final sidebarW = _sidebarCollapsed
        ? AppDims.sidebarCollapsedWidth
        : AppDims.sidebarWidth;
    // نفس حدود العرض المعروض في البناء (340 = مساحة التطبيق الدنيا + الفاصل).
    const minPanel = 320.0;
    final avail = (area - sidebarW).clamp(480.0, double.infinity).toDouble();
    final maxPanelRaw = avail - 340.0;
    final maxPanel = maxPanelRaw > minPanel ? maxPanelRaw : minPanel;
    final appSide = area - _whatsBase;
    double target = _whatsBase;
    if (_whatsHover && _whatsOpen && !_draggingSplit) {
      if (_whatsHovered && !_appHovered) {
        target = appSide > _whatsBase ? appSide : _whatsBase;
      } else if (_appHovered && !_whatsHovered) {
        target = appSide < _whatsBase ? appSide : _whatsBase;
      }
    }
    if (target < minPanel) target = minPanel;
    if (target > maxPanel) target = maxPanel;
    _splitController.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  /// يعيد قراءة تفضيلات واتساب ويطبّقها فوراً (عند تغييرها من الإعدادات).
  void _reloadWhatsPrefs() {
    DeviceSettings.whatsappSide().then((side) {
      if (mounted) setState(() => _whatsSide = side);
    });
    DeviceSettings.whatsappBackground().then((v) {
      if (mounted) setState(() => _whatsBackground = v);
    });
    DeviceSettings.whatsappWidth().then((w) {
      _whatsBase = w;
      if (mounted) _applySplitTarget();
    });
    DeviceSettings.whatsappHoverExpand().then((v) {
      if (!mounted) return;
      setState(() => _whatsHover = v);
      // عند التعطيل: توقّف أثر المرور فوراً وعُد للعرض الأساسي.
      if (!v) {
        _whatsHovered = false;
        _appHovered = false;
        _applySplitTarget();
      }
    });
  }

  Future<void> _openAlerts() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(
          Icons.notifications_active_rounded,
          color: AppUi.tone(dialogContext, AppColors.warning),
        ),
        title: const Text('تنبيهات الصندوق'),
        content: SizedBox(
          width: 430,
          child: _activeAlerts.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Text('لا توجد تنبيهات حالياً — كل شيء سليم ✓'),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: _activeAlerts.length,
                  separatorBuilder: (_, __) => const Divider(height: 14),
                  itemBuilder: (context, i) {
                    final a = _activeAlerts[i];
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          a.severe
                              ? Icons.error_rounded
                              : Icons.warning_amber_rounded,
                          size: 18,
                          color: AppUi.tone(
                            context,
                            a.severe ? AppColors.error : AppColors.warning,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                a.message,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppUi.textSecondary(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إغلاق'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(dialogContext);
              _openRoot('/cashbox');
            },
            icon: const Icon(Icons.fact_check_rounded),
            label: const Text('فحص الصناديق'),
          ),
        ],
      ),
    );
  }

  String _rootOf(String? route) {
    switch (route) {
      case '/currency_detail':
        return '/cashbox';
      case '/home':
      case '/':
      case null:
        return '/dashboard';
      default:
        return route;
    }
  }

  void _syncRoute(String? route) {
    final next = route == null || route == '/home' ? '/dashboard' : route;
    final selected = _rootOf(next);
    if (next == _currentRoute && selected == _selectedRoute) return;
    setState(() {
      _currentRoute = next;
      _selectedRoute = selected;
    });
  }

  void _openRoot(String route, {Object? arguments}) {
    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    _syncRoute(route);
    nav.popUntil((r) => r.isFirst);
    if (route != '/dashboard' && route != '/home') {
      nav.pushNamed(route, arguments: arguments ?? widget.user);
    }
  }

  void _open(String route, {Object? arguments}) {
    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    _syncRoute(route);
    nav.pushNamed(route, arguments: arguments ?? widget.user);
  }

  void _goHome() => _openRoot('/dashboard');

  void _goBack() {
    final nav = _navigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.pop();
      return;
    }
    if (_currentRoute != '/dashboard') _goHome();
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(
          Icons.logout_rounded,
          color: AppUi.tone(dialogContext, AppColors.error),
          size: 26,
        ),
        title: const Text('تسجيل الخروج'),
        content: const Text('هل تريد إنهاء الجلسة الحالية والعودة لشاشة الدخول؟'),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.logout_rounded),
            label: const Text('خروج'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    DeviceSettings.activeUserId = null;
    await DeviceSettings.clearRememberedUser();
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true)
        .pushNamedAndRemoveUntil('/login', (_) => false);
  }

  void _refresh() => setState(() => _refreshToken++);

  void _toggleSidebar() =>
      setState(() => _sidebarCollapsed = !_sidebarCollapsed);

  void _toggleTheme() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    widget.onThemeModeChanged(isDark ? ThemeMode.light : ThemeMode.dark);
  }

  Route<dynamic> _onGenerateRoute(RouteSettings settings) {
    final name = settings.name ?? '/dashboard';
    final args = settings.arguments;
    if (DeviceSettings.activeUserId != widget.user.id ||
        (args is User && args.id != widget.user.id)) {
      return MaterialPageRoute<void>(
        settings: settings,
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => Navigator.of(context, rootNavigator: true)
                  .pushNamedAndRemoveUntil('/login', (_) => false),
              child: const Text('انتهت الجلسة أو تعذر التحقق منها. تسجيل الدخول'),
            ),
          ),
        ),
      );
    }
    final user = widget.user;
    final mapArgs = args is Map ? Map<String, dynamic>.from(args) : null;

    late final Widget page;
    switch (name) {
      case '/dashboard':
      case '/home':
        page = DashboardPage(
          key: ValueKey('dash-$_refreshToken'),
          db: widget.db,
          user: user,
        );
        break;
      case '/add_delivery':
        page = AddDeliveryPage(db: widget.db, user: user);
        break;
      case '/add_receive':
        page = AddReceivePage(db: widget.db, user: user);
        break;
      case '/add_sent':
        page = AddSentPage(db: widget.db, user: user);
        break;
      case '/add_exchange':
        page = AddExchangePage(db: widget.db, user: user);
        break;
      case '/records':
        page = RecordsPage(
          key: ValueKey('records-$_refreshToken'),
          db: widget.db,
          user: user,
        );
        break;
      case '/pending':
        page = PendingRecordsPage(
          key: ValueKey('pending-$_refreshToken'),
          db: widget.db,
          user: user,
        );
        break;
      case '/import_pending':
        page = ImportPendingPage(db: widget.db, user: user);
        break;
      case '/cashbox':
        page = CashboxPage(key: ValueKey('cash-$_refreshToken'), db: widget.db);
        break;
      case '/currency_detail':
        final currency = mapArgs?['currency'];
        final boxType = (mapArgs?['boxType'] as String?) ?? 'كامل';
        final showAfter = mapArgs?['showAfterDelivery'] == true;
        if (currency is Currency) {
          page = CurrencyDetailPage(
            db: widget.db,
            currency: currency,
            boxType: boxType,
            initialShowAfterDelivery: showAfter,
          );
        } else {
          page = CashboxPage(db: widget.db);
        }
        break;
      case '/add_currency':
        page = CurrencyEditorPage(db: widget.db);
        break;
      case '/daily_report':
        page = DailyReportPage(
          key: ValueKey('report-$_refreshToken'),
          db: widget.db,
        );
        break;
      case '/reconciliation':
        page = ReconciliationPage(db: widget.db, user: user);
        break;
      case '/office_setup':
        page = OfficeSetupPage(db: widget.db, user: user);
        break;
      case '/support':
        page = SupportPage(db: widget.db, user: user);
        break;
      case '/settings':
        page = SettingsPage(
          db: widget.db,
          user: user,
          themeMode: widget.themeMode,
          onThemeModeChanged: widget.onThemeModeChanged,
        );
        break;
      default:
        page = DashboardPage(db: widget.db, user: user);
    }

    return PageRouteBuilder(
      settings: settings,
      pageBuilder: (_, __, ___) => page,
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 150),
      transitionsBuilder: (_, animation, __, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.014),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final canGoBack = _currentRoute != '/dashboard';
    final title = kShellTitles[_currentRoute] ?? 'FinAxis';
    // شريط ثابت أعلى المحتوى — بلا ملاحظات، وعنوانه تحيّة في اللوحة.
    final barTitle = _currentRoute == '/dashboard'
        ? '${_greetingText()}، ${widget.user.username}'
        : title;

    return ShellScope(
      currentRoute: _currentRoute,
      openRoot: _openRoot,
      open: _open,
      goHome: _goHome,
      goBack: _goBack,
      openWhatsApp: () {
        if (!_whatsOpen) _toggleWhats();
      },
      applyWhatsSide: _setWhatsSide,
      reloadWhatsPrefs: _reloadWhatsPrefs,
      child: Shortcuts(
        shortcuts: <ShortcutActivator, Intent>{
          const SingleActivator(LogicalKeyboardKey.f5): const _RefreshIntent(),
          const SingleActivator(LogicalKeyboardKey.keyB, control: true):
              const _ToggleSidebarIntent(),
          const SingleActivator(LogicalKeyboardKey.keyH, control: true):
              const _GoHomeIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _RefreshIntent: CallbackAction<_RefreshIntent>(
              onInvoke: (_) {
                _refresh();
                return null;
              },
            ),
            _ToggleSidebarIntent: CallbackAction<_ToggleSidebarIntent>(
              onInvoke: (_) {
                _toggleSidebar();
                return null;
              },
            ),
            _GoHomeIntent: CallbackAction<_GoHomeIntent>(
              onInvoke: (_) {
                _goHome();
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              body: MouseRegion(
                hitTestBehavior: HitTestBehavior.translucent,
                onHover: _whatsHover && _whatsOpen
                    ? (e) => _updateSplitHover(e.localPosition.dx)
                    : null,
                onExit: (_) => _resetWhatsHover(),
                child: LayoutBuilder(
                builder: (context, constraints) {
                  _bodyWidth = constraints.maxWidth;
                  // عرض اللوحة **بكسل ثابت** لا يتأثر بتكبير/تصغير
                  // النافذة — يتغيّر بالسحب والمرور فقط (انظر _panelDisplayWidth).

                  // في RTL يُقلب ترتيب الصف — نحدد موضع اللوحة الفيزيائي
                  // صراحة كي يوافق الاسم («اليمين» = يمين الشاشة فعلاً).
                  final isRtl =
                      Directionality.of(context) == TextDirection.rtl;
                  final panelVisualRight = _whatsSide == 'right';
                  // في RTL يكون العنصر الأول في الصف هو الأيمن بصرياً.
                  final panelFirst = panelVisualRight == isRtl;

                  // نسخة واحدة من اللوحة — يتغيّر عرضها فقط عبر AnimatedBuilder.
                  final whatsappPanel = WhatsAppPanel(
                    key: const ValueKey('whats-panel'),
                    onRight: panelVisualRight,
                    onClose: _toggleWhats,
                    onToggleSide: () => _setWhatsSide(
                      panelVisualRight ? 'left' : 'right',
                    ),
                  );

                  // الشريط الرفيع + مساحة إمساك غير مرئية حوله.
                  final divider = _SplitHoverDivider(
                    onDragUpdate: (dx) {
                      // المقبض يتبع المؤشر حرفياً: لوحة يمين → السحب
                      // لليمين يصغّرها — لوحة يسار → يوسعها.
                      _draggingSplit = true;
                      final sign = panelVisualRight ? -1.0 : 1.0;
                      _splitController.stop();
                      _splitController.value = (_splitController.value +
                              sign * dx)
                          .clamp(220.0, 2000.0);
                    },
                    onDragEnd: () {
                      // الحفظ عند الإفلات ضمن حدود معقولة.
                      _draggingSplit = false;
                      _whatsBase = _splitController.value.clamp(320.0, 900.0);
                      _splitController.animateTo(
                        _whatsBase,
                        duration: const Duration(milliseconds: 120),
                      );
                      _saveWhatsFactor();
                    },
                  );

                  final sizedWhatsPanel = AnimatedBuilder(
                    animation: _splitController,
                    builder: (context, _) {
                      return SizedBox(
                        width: _panelDisplayWidth(),
                        child: whatsappPanel,
                      );
                    },
                  );

                  final appContent = Expanded(
                    child: Column(
                        children: [
                          _WindowsTitleBar(
                            title: title,
                            breadcrumb: canGoBack ? 'الرئيسية' : null,
                            showBack: canGoBack,
                            onBack: _goBack,
                            onHome: _goHome,
                            alertCount: _activeAlerts.length,
                            onAlerts: _openAlerts,
                            onToggleTheme: _toggleTheme,
                            onSettings: () => _openRoot('/settings'),
                          ),
                          // شريط ثابت معلّق فوق المحتوى مباشرة — بلا ملاحظات.
                          TimaHeaderPanel(
                            icon: _routeIconFor(_currentRoute),
                            title: barTitle,
                          ),
                          Expanded(
                            child: PopScope(
                              canPop: false,
                              onPopInvokedWithResult: (didPop, _) {
                                if (didPop) return;
                                _goBack();
                              },
                              child: Navigator(
                                key: _navigatorKey,
                                initialRoute: '/dashboard',
                                onGenerateRoute: _onGenerateRoute,
                                observers: [
                                  _ShellRouteObserver(onRoute: _syncRoute),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                  );

                  return Row(
                    children: [
                      if (_whatsOpen && panelFirst) ...[
                        sizedWhatsPanel,
                        divider,
                      ],
                      WindowsSidebar(
                        user: widget.user,
                        selectedRoute: _selectedRoute,
                        onSelect: (route) => route == '/whatsapp'
                            ? _toggleWhats()
                            : _openRoot(route),
                        onLogout: _logout,
                        collapsed: _sidebarCollapsed,
                        onToggleCollapse: _toggleSidebar,
                      ),
                      appContent,
                      if (_whatsOpen && !panelFirst) ...[
                        divider,
                        sizedWhatsPanel,
                      ],
                    ],
                  );
                },
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RefreshIntent extends Intent {
  const _RefreshIntent();
}

/// تحيّة حسب الوقت — تُستخدم في الشريط الثابت أعلى اللوحة.
String _greetingText() {
  final hour = DateTime.now().hour;
  if (hour < 12) return 'صباح الخير';
  if (hour < 17) return 'طاب يومك';
  return 'مساء الخير';
}

/// أيقونة المسار للشريط الثابت — من بنود الشريط الجانبي وبقيّة المسارات.
IconData _routeIconFor(String route) {
  for (final group in kShellNavGroups) {
    for (final item in group.items) {
      if (item.route == route) return item.selectedIcon;
    }
  }
  switch (route) {
    case '/import_pending':
      return Icons.upload_file_rounded;
    case '/office_setup':
      return Icons.storefront_rounded;
    default:
      return Icons.dashboard_rounded;
  }
}

class _ToggleSidebarIntent extends Intent {
  const _ToggleSidebarIntent();
}

class _GoHomeIntent extends Intent {
  const _GoHomeIntent();
}

/// فاصل السحب بين لوحة واتساب والتطبيق: شريط مرئي رفيع، وحوله
/// مساحة إمساك غير مرئية تجعل الإمساك به سهلاً دون دقّة مفرطة.
class _SplitHoverDivider extends StatelessWidget {
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;

  /// العرض الكلي لمنطقة الإمساك — المرئي منها الشريط الرفيع فقط.
  static const double width = 22;
  static const double _barWidth = 5;

  const _SplitHoverDivider({
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) =>
            onDragUpdate(details.primaryDelta ?? 0),
        onHorizontalDragEnd: (_) => onDragEnd(),
        child: SizedBox(
          width: width,
          height: double.infinity,
          child: Center(
            child: Container(
              width: _barWidth,
              height: 64,
              decoration: BoxDecoration(
                color: AppUi.borderStrong(context).withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShellRouteObserver extends NavigatorObserver {
  final ValueChanged<String?> onRoute;

  _ShellRouteObserver({required this.onRoute});

  void _emit(Route<dynamic>? route) {
    final name = route?.settings.name;
    WidgetsBinding.instance.addPostFrameCallback((_) => onRoute(name));
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _emit(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _emit(previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _emit(newRoute);
}

/// شريط العنوان العلوي — مسار التنقل + أدوات سريعة.
class _WindowsTitleBar extends StatelessWidget {
  final String title;
  final String? breadcrumb;
  final bool showBack;
  final VoidCallback onBack;
  final VoidCallback onHome;
  final int alertCount;
  final VoidCallback onAlerts;
  final VoidCallback onToggleTheme;
  final VoidCallback onSettings;

  const _WindowsTitleBar({
    required this.title,
    required this.breadcrumb,
    required this.showBack,
    required this.onBack,
    required this.onHome,
    required this.alertCount,
    required this.onAlerts,
    required this.onToggleTheme,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final dark = AppUi.isDark(context);

    return Container(
      height: AppDims.titleBarHeight,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: dark ? const [Color(0xFF10263D), Color(0xFF173652)] : const [Color(0xFFFFFFFF), Color(0xFFF5F7FA)]),
        border: Border(bottom: BorderSide(color: AppUi.border(context))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          IconButton(
            style: IconButton.styleFrom(backgroundColor: AppUi.sunken(context), foregroundColor: AppUi.accent(context)),
            tooltip: showBack ? 'رجوع' : 'الرئيسية',
            onPressed: showBack ? onBack : onHome,
            icon: Icon(
              showBack ? Icons.arrow_back_rounded : Icons.home_rounded,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (breadcrumb != null) ...[
                  Flexible(
                    child: InkWell(
                      onTap: onHome,
                      borderRadius: BorderRadius.circular(AppDims.radiusSm),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Text(
                          breadcrumb!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppUi.textSecondary(context),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_left_rounded,
                    size: 17,
                    color: AppUi.textSecondary(context),
                  ),
                  const SizedBox(width: 2),
                ],
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppUi.textPrimary(context),
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          Container(width: 1, height: 24, color: AppUi.border(context)),
          const SizedBox(width: 6),
          IconButton(
            tooltip: alertCount > 0
                ? 'تنبيهات الصندوق ($alertCount)'
                : 'تنبيهات الصندوق',
            onPressed: onAlerts,
            icon: Badge(
              backgroundColor: AppColors.error,
              isLabelVisible: alertCount > 0,
              label: Text('$alertCount'),
              child: Icon(
                alertCount > 0
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_none_rounded,
              ),
            ),
          ),
          IconButton(
            style: IconButton.styleFrom(foregroundColor: AppUi.accent(context)),
            tooltip: dark ? 'الوضع الفاتح' : 'الوضع الداكن',
            onPressed: onToggleTheme,
            icon: Icon(
              dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            ),
          ),
          IconButton(
            tooltip: 'الإعدادات',
            onPressed: onSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// لوحة المعلومات
// ---------------------------------------------------------------------------

/// عرض المساحة المحجوزة على الحافة لشريط الإجراءات الثابت.
const double _kRailGutter = 78;

class DashboardPage extends StatefulWidget {
  final AppDatabase db;
  final User user;

  const DashboardPage({super.key, required this.db, required this.user});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with TxActions<DashboardPage> {
  /// مفاتيح التنبيهات التي سبق أن رنّ لها الصوت، حتى لا يتكرّر
  /// الرنين مع كل إعادة بناء أو تحديث للوحة.
  final Set<String> _announced = {};

  // ---- البحث الشامل والتصفية ----
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  Timer? _autoTimer;
  String _query = '';
  String _typeFilter = 'all';
  String _statusFilter = 'all';
  int _visibleCount = 20;

  /// خرائط العمل لإجراءات الحركات المشتركة (نفس منطق سجل الحركات).
  Map<int, Currency> _currencies = {};
  final Set<int> _expandedIds = {};

  @override
  AppDatabase get txDb => widget.db;
  @override
  User get txUser => widget.user;
  @override
  Map<int, Currency> get txCurrencies => _currencies;
  @override
  Future<void> refreshTxData() async {
    // إعادة بناء اللوحة تعيد جلب بيانات FutureBuilder تلقائياً.
    if (mounted) setState(() {});
  }

  bool get _searchActive =>
      _query.trim().isNotEmpty ||
      _typeFilter != 'all' ||
      _statusFilter != 'all';

  @override
  void initState() {
    super.initState();
    // تحديث تلقائي هادئ كل 30 ثانية (يعيد جلب البيانات بلا فقدان
    // لحالة البحث أو موضع التمرير).
    _autoTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        _query = value;
        _visibleCount = 20;
      });
    });
  }

  void _setTypeFilter(String value) => setState(() {
        _typeFilter = value;
        _visibleCount = 20;
      });

  void _setStatusFilter(String value) => setState(() {
        _statusFilter = value;
        _visibleCount = 20;
      });

  void _clearSearch() {
    _debounce?.cancel();
    _searchCtrl.clear();
    setState(() {
      _query = '';
      _typeFilter = 'all';
      _statusFilter = 'all';
      _visibleCount = 20;
    });
  }

  /// يصفّي الحركات حسب النص + النوع + الحالة (الأحدث أولاً).
  List<Transaction> _applySearch(
    List<Transaction> all,
    Map<int, String> codes,
  ) {
    final q = _query.trim().toLowerCase();
    final out = <Transaction>[];
    for (final t in all) {
      if (!_matchesStatus(t)) continue;
      if (!_matchesType(t)) continue;
      if (q.isNotEmpty && !_matchesQuery(t, q, codes)) continue;
      out.add(t);
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  bool _matchesStatus(Transaction t) {
    final cancelled = t.movementState == 'ملغية' || t.status == 'الغاء';
    switch (_statusFilter) {
      case 'active':
        return !cancelled;
      case 'cancelled':
        return cancelled;
      case 'delivered':
        return t.status == 'تم التسليم';
      case 'pending':
        return t.type == 'حركة تسليم' &&
            t.status == 'مضافة' &&
            t.movementState == 'مفعلة';
    }
    return true;
  }

  bool _matchesType(Transaction t) => switch (_typeFilter) {
        'delivery' => t.type == 'حركة تسليم',
        'receive' => t.type == 'حركة استلام',
        'sent' => t.type == 'حركة مرسلة',
        'exchange' => t.type == 'حركة تسوية',
        'user' => t.type == 'حركة يوزر',
        _ => true,
      };

  /// بحث شامل: الاسم، النوع، الحالة، الملاحظة، العملية، المسجّل،
  /// المبلغ، ورموز العملات.
  bool _matchesQuery(Transaction t, String q, Map<int, String> codes) {
    final code = (codes[t.currencyId] ?? '').toLowerCase();
    final target = t.targetCurrencyId == null
        ? ''
        : (codes[t.targetCurrencyId!] ?? '').toLowerCase();
    return (t.beneficiary ?? '').toLowerCase().contains(q) ||
        t.type.toLowerCase().contains(q) ||
        t.status.toLowerCase().contains(q) ||
        (t.operation ?? '').toLowerCase().contains(q) ||
        (t.note ?? '').toLowerCase().contains(q) ||
        t.createdByName.toLowerCase().contains(q) ||
        code.contains(q) ||
        target.contains(q) ||
        t.amount.toStringAsFixed(2).contains(q) ||
        t.amount.toString().contains(q);
  }

  /// نتائج البحث — نفس بطاقة سجل الحركات تماماً بنفس الأزرار والمنطق
  /// (تسليم/إلغاء/تراجع/تعديل/طباعة/سجل التعديلات) عبر TxActions.
  Widget _buildSearchResults(
    BuildContext context,
    List<Transaction> visible,
    int total,
  ) {
    return TimaPanel(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TimaSectionTitle(
            icon: Icons.manage_search_rounded,
            title: 'نتائج البحث',
            subtitle: total == 0
                ? 'لا نتائج مطابقة'
                : 'معروض ${visible.length} من $total',
            trailing: TextButton.icon(
              onPressed: _clearSearch,
              icon: const Icon(Icons.clear_all_rounded, size: 18),
              label: const Text('مسح البحث'),
            ),
          ),
          const SizedBox(height: 10),
          if (total == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Column(
                children: [
                  Icon(
                    Icons.search_off_rounded,
                    size: 32,
                    color: AppUi.textSecondary(context),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'لا توجد حركات مطابقة لهذا البحث',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            )
          else ...[
            for (var i = 0; i < visible.length; i++) _searchRow(visible[i], i),
            if (total > visible.length) ...[
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.center,
                child: OutlinedButton.icon(
                  onPressed: () => setState(() => _visibleCount += 20),
                  icon: const Icon(Icons.expand_more_rounded),
                  label: Text('عرض المزيد (معروض ${visible.length} من $total)'),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _searchRow(Transaction tx, int index) {
    return TxStaggered(
      index: index,
      child: TransactionRow(
        key: ValueKey('dash-tx-${tx.id}'),
        transaction: tx,
        policy: policyOfTx(tx),
        kind: kindOfTx(tx.type),
        icon: iconOfTx(kindOfTx(tx.type)),
        tint: colorOfTx(kindOfTx(tx.type)),
        currencyCode: txCurrencyCode,
        currencyName: txCurrencyName,
        formatAmount: formatTxAmount,
        formatDate: formatTxDate,
        expanded: _expandedIds.contains(tx.id),
        busy: busyTxId == tx.id,
        onToggle: () => setState(() {
          if (_expandedIds.contains(tx.id)) {
            _expandedIds.remove(tx.id);
          } else {
            _expandedIds.add(tx.id);
          }
        }),
        onEdit: () => editTx(tx),
        onCancel: () => cancelTx(tx),
        onDeliver: () => deliverTx(tx),
        onRevertCancel: () => revertCancellation(tx),
        onRevertDelivery: () => revertDelivery(tx),
        onPrint: () => printTxReceipt(tx),
        loadEdits: () => db.getEditsForTransaction(tx.id),
      ),
    );
  }

  AppDatabase get db => widget.db;
  User get user => widget.user;

  
  /// يرنّ مرة واحدة لكل مجموعة تنبيهات جديدة.
  void _announceWarnings(List<CashAlert> warnings) {
    if (warnings.isEmpty) return;
    final key = warnings.map((w) => w.key).join(',');
    if (_announced.contains(key)) return;
    _announced.add(key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppSound.play(TimaSound.alert);
    });
  }

  @override
  Widget build(BuildContext context) {
    return TimaPageBackground(
      child: FutureBuilder<List<Object>>(
        future: Future.wait<Object>([
          db.getAllTransactions(),
          CashboxBalanceCalculator.calculate(db),
          db.getAllCurrencies(),
          DeviceSettings.allMinBalances(),
        ]),
        builder: (context, snapshot) {
          // hasData بدل connectionState: التحديث التلقائي يعيد الجلب
          // في الخلفية بلا وميض شاشة تحميل.
          if (!snapshot.hasData) {
            return const TimaLoader(message: 'جارٍ تحميل بيانات اليوم…');
          }

          final data = snapshot.data;
          final transactions = data != null && data.isNotEmpty
              ? data[0] as List<Transaction>
              : <Transaction>[];
          final cash = data != null && data.length > 1
              ? data[1] as Map<int, CurrencyCashSummary>
              : <int, CurrencyCashSummary>{};
          final currencies = data != null && data.length > 2
              ? data[2] as List<Currency>
              : <Currency>[];
          final minBals = data != null && data.length > 3
              ? data[3] as Map<int, double>
              : <int, double>{};
          _currencies = {for (final c in currencies) c.id: c};

          final pendingDelivery = transactions
              .where(
                (t) =>
                    t.type == "حركة تسليم" &&
                    t.status == "مضافة" &&
                    t.movementState == "مفعلة",
              )
              .length;

          final today = DateTime.now();
          final todayTransactions = transactions.where((t) {
            final d = t.createdAt.toLocal();
            return d.year == today.year &&
                d.month == today.month &&
                d.day == today.day;
          }).toList();
          final todayCount = todayTransactions.length;

          // التنبيهات بمعايير موحّدة: سالب / منخفض / مخاطر المعلّقات.
          final warnings = CashAlerts.evaluateWith(
            cash,
            minBals: minBals,
          );

          final recent = [...transactions]
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          final latest = recent.take(6).toList();

          // خرائط رموز العملات للبحث + نتائج البحث الحالية.
          final currencyCodes = <int, String>{
            for (final c in _currencies.values) c.id: c.code,
          };
          final searchResults = _searchActive
              ? _applySearch(transactions, currencyCodes)
              : const <Transaction>[];
          final visibleResults = searchResults.length > _visibleCount
              ? searchResults.sublist(0, _visibleCount)
              : searchResults;

          _announceWarnings(warnings);

          return LayoutBuilder(
            builder: (context, constraints) {
              // مساحة محجوزة لشريط الإجراءات الثابت على الحافة.
              final width = constraints.maxWidth - _kRailGutter;
              final splitLayout = width >= 1050;

              final activitySection = _RecentActivityCard(latest: latest, currencies: currencyCodes);
              final currencySection = _LowBalancesCard(
                summaries: cash.values.toList(),
                minBals: minBals,
              );

              return Stack(
                children: [
                  Scrollbar(
                child: ListView(
                  padding: const EdgeInsetsDirectional.only(
                    start: AppDims.pagePadding,
                    end: _kRailGutter,
                    top: 18,
                    bottom: 18,
                  ),
                  children: [
                    TimaContentWidth(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          
                          if (!_searchActive) ...[
                            _FinAxisDashboardHero(employee: user.username, today: todayCount, pending: pendingDelivery),
                            const SizedBox(height: 18),
                          ],
                          // ---- البحث الشامل ----
                          _SearchPanel(
                            controller: _searchCtrl,
                            onChanged: _onSearchChanged,
                            onClear: _clearSearch,
                            typeFilter: _typeFilter,
                            onTypeFilter: _setTypeFilter,
                            statusFilter: _statusFilter,
                            onStatusFilter: _setStatusFilter,
                            active: _searchActive,
                            resultCount: searchResults.length,
                          ),
                          const SizedBox(height: 16),

                          // ---- نتائج البحث تحلّ محل اللوحة عند البحث ----
                          if (_searchActive) ...[
                            _buildSearchResults(
                              context,
                              visibleResults,
                              searchResults.length,
                            ),
                          ] else ...[
                          // ---- التنبيهات: أعلى الصفحة لأنها الأهم ----
                          if (warnings.isNotEmpty) ...[
                            TimaSectionTitle(
                              icon: Icons.warning_amber_rounded,
                              title: 'تنبيهات الأرصدة',
                              subtitle:
                                  'راجع الأرصدة قبل تنفيذ الحركات المعلّقة',
                              trailing: TimaStatusPill(
                                label: '${warnings.length}',
                                color: AppColors.warning,
                                icon: Icons.notifications_active_rounded,
                                solid: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            ...warnings.map(
                              (alert) => _WarningTile(alert: alert),
                            ),
                            const SizedBox(height: AppDims.sectionGap),
                          ],

                          // ---- المؤشرات ----
                          // امتداد ثابت للارتفاع وحدّ أدنى/أقصى للعرض: تبقى
                          // البطاقات بحجم أنيق مهما ضاقت النافذة، بدل أن
                          // تتضخّم كما يحدث مع نسبة أبعاد ثابتة.
                          GridView(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 300,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                  mainAxisExtent: 112,
                                ),
                            children: [
                              _FinAxisMetricCard(
                                label: 'حركات اليوم',
                                value: '$todayCount',
                                icon: Icons.today_rounded,
                                color: AppColors.ocean,
                                caption: 'منذ منتصف الليل',
                                onTap: () => TimaNav.open(context, '/records'),
                              ),
                              _FinAxisMetricCard(
                                label: 'تسليم معلّق',
                                value: '$pendingDelivery',
                                icon: Icons.pending_actions_rounded,
                                color: AppColors.warning,
                                caption: 'بانتظار التنفيذ',
                                onTap: () => TimaNav.open(context, '/pending'),
                              ),
                              _FinAxisMetricCard(
                                label: 'إجمالي الحركات',
                                value: '${transactions.length}',
                                icon: Icons.receipt_long_rounded,
                                color: AppColors.success,
                                caption: 'منذ بداية التشغيل',
                                onTap: () => TimaNav.open(context, '/records'),
                              ),
                            ],
                          ),


                          const SizedBox(height: 18),
                          const _FinAxisQuickActions(),
                          const SizedBox(height: 18),
                          _FinAxisCurrencyOverview(summaries: cash.values.toList()),
                          // ---- النشاط والأرصدة ----
                          const SizedBox(height: AppDims.sectionGap),
                          if (splitLayout)
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(flex: 3, child: activitySection),
                                  const SizedBox(width: 14),
                                  Expanded(flex: 2, child: currencySection),
                                ],
                              ),
                            )
                          else ...[
                            activitySection,
                            const SizedBox(height: 14),
                            currencySection,
                          ],
                          const SizedBox(height: 20),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                  ),
                  Positioned.directional(
                    textDirection: Directionality.of(context),
                    end: 0, top: 0, bottom: 0,
                    child: const QuickActionRail(),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  }

// ---------------------------------------------------------------------------
// البحث الشامل والتصفية
// ---------------------------------------------------------------------------

/// مربع البحث + مصافي النوع والحالة — تصميم مرتّب بأنيق:
/// حقل بحث بارز، وشريط مصافي رفيع بأزرار منسدلة وحدّات واضحة.
class _SearchPanel extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final String typeFilter;
  final ValueChanged<String> onTypeFilter;
  final String statusFilter;
  final ValueChanged<String> onStatusFilter;
  final bool active;
  final int resultCount;

  const _SearchPanel({
    required this.controller,
    required this.onChanged,
    required this.onClear,
    required this.typeFilter,
    required this.onTypeFilter,
    required this.statusFilter,
    required this.onStatusFilter,
    required this.active,
    required this.resultCount,
  });

  static const List<(String, String)> _types = [
    ('all', 'كل الأنواع'),
    ('delivery', 'تسليم'),
    ('receive', 'استلام'),
    ('sent', 'مرسلة'),
    ('exchange', 'تسوية'),
    ('user', 'يوزر'),
  ];

  static const List<(String, String)> _statuses = [
    ('all', 'كل الحالات'),
    ('active', 'مفعلة'),
    ('delivered', 'تم التسليم'),
    ('pending', 'معلقة'),
    ('cancelled', 'ملغية'),
  ];

  String _labelOf(List<(String, String)> options, String value) {
    for (final o in options) {
      if (o.$1 == value) return o.$2;
    }
    return options.first.$2;
  }

  @override
  Widget build(BuildContext context) {
    return TimaPanel(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ---- حقل البحث ----
          TextField(
            controller: controller,
            onChanged: onChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم، المبلغ، الملاحظة، العملة، أو المسجِّل…',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: controller.text.isNotEmpty
                  ? IconButton(
                      tooltip: 'مسح البحث',
                      onPressed: onClear,
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : null,
              filled: true,
              fillColor: AppUi.sunken(context),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 11,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppDims.radius),
                borderSide: BorderSide(color: AppUi.border(context)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppDims.radius),
                borderSide: BorderSide(color: AppUi.border(context)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppDims.radius),
                borderSide: BorderSide(
                  color: AppUi.accent(context),
                  width: 1.4,
                ),
              ),
            ),
          ),
          const SizedBox(height: 9),

          // ---- شريط المصافي الرفيع ----
          Row(
            children: [
              _FilterPill(
                icon: Icons.category_rounded,
                label: 'النوع',
                value: _labelOf(_types, typeFilter),
                options: _types,
                selected: typeFilter,
                onSelect: onTypeFilter,
              ),
              const SizedBox(width: 8),
              _FilterPill(
                icon: Icons.flag_rounded,
                label: 'الحالة',
                value: _labelOf(_statuses, statusFilter),
                options: _statuses,
                selected: statusFilter,
                onSelect: onStatusFilter,
              ),
              const Spacer(),
              if (active) ...[
                TimaStatusPill(
                  label: '$resultCount نتيجة',
                  color: AppColors.ocean,
                  icon: Icons.filter_alt_rounded,
                  solid: true,
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: onClear,
                  icon: const Icon(Icons.clear_all_rounded, size: 16),
                  label: const Text('مسح', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// زر مصفي منسدل صغير — يعرض المسمّى الحالي وقائمة الخيارات.
class _FilterPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final List<(String, String)> options;
  final String selected;
  final ValueChanged<String> onSelect;

  const _FilterPill({
    required this.icon,
    required this.label,
    required this.value,
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final isActive = selected != 'all';
    final accent = AppUi.accent(context);

    return PopupMenuButton<String>(
      tooltip: label,
      onSelected: onSelect,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDims.radius),
      ),
      itemBuilder: (context) => [
        for (final o in options)
          PopupMenuItem<String>(
            value: o.$1,
            height: 34,
            child: Row(
              children: [
                Icon(
                  o.$1 == selected
                      ? Icons.check_circle_rounded
                      : Icons.circle_outlined,
                  size: 15,
                  color: o.$1 == selected
                      ? accent
                      : AppUi.textSecondary(context),
                ),
                const SizedBox(width: 8),
                Text(o.$2, style: const TextStyle(fontSize: 12.5)),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isActive
              ? accent.withValues(alpha: 0.10)
              : AppUi.sunken(context),
          borderRadius: BorderRadius.circular(AppDims.radiusSm),
          border: Border.all(
            color: isActive
                ? accent.withValues(alpha: 0.45)
                : AppUi.border(context),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: AppUi.textSecondary(context)),
            const SizedBox(width: 5),
            Text(
              '$label: ',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppUi.textSecondary(context),
              ),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: isActive
                    ? accent
                    : AppUi.textPrimary(context),
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              Icons.expand_more_rounded,
              size: 15,
              color: AppUi.textSecondary(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _WarningTile extends StatelessWidget {
  final CashAlert alert;

  const _WarningTile({required this.alert});

  @override
  Widget build(BuildContext context) {
    final color = AppUi.tone(
      context,
      alert.severe ? AppColors.error : AppColors.warning,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: AppUi.isDark(context) ? 0.10 : 0.07),
          borderRadius: BorderRadius.circular(AppDims.radius),
          border: Border.all(color: color.withValues(alpha: 0.32)),
        ),
        child: Row(
          children: [
            Icon(
              alert.severe
                  ? Icons.error_rounded
                  : Icons.warning_amber_rounded,
              color: color,
              size: 19,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: TextStyle(
                    color: AppUi.textPrimary(context),
                    fontSize: 13,
                    height: 1.45,
                  ),
                  children: [
                    TextSpan(
                      text: '${alert.title}: ',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    TextSpan(text: alert.message),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            TextButton(
              onPressed: () => TimaNav.open(context, '/cashbox'),
              child: const Text('فحص'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentActivityCard extends StatelessWidget {
  final List<Transaction> latest;

  final Map<int, String> currencies;
  const _RecentActivityCard({required this.latest, required this.currencies});

  IconData _iconFor(String type) {
    if (type.contains('تسليم')) return Icons.outbox_rounded;
    if (type.contains('استلام')) return Icons.move_to_inbox_rounded;
    if (type.contains('مرسلة')) return Icons.send_rounded;
    if (type.contains('صرف') || type.contains('تسوية')) {
      return Icons.currency_exchange_rounded;
    }
    return Icons.description_rounded;
  }

  Color _colorFor(String type) {
    if (type.contains('تسليم')) return AppColors.warning;
    if (type.contains('استلام')) return AppColors.success;
    if (type.contains('مرسلة')) return AppColors.ocean;
    if (type.contains('صرف') || type.contains('تسوية')) {
      return AppColors.brandGold;
    }
    return AppColors.neutral500;
  }

  String _time(DateTime date) {
    final local = date.toLocal();
    final h = local.hour.toString().padLeft(2, '0');
    final m = local.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    return TimaPanel(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TimaSectionTitle(
            icon: Icons.history_rounded,
            title: 'آخر الحركات',
            subtitle: 'أحدث ٦ عمليات مسجّلة',
            trailing: TextButton(
              onPressed: () => TimaNav.open(context, '/records'),
              child: const Text('عرض الكل'),
            ),
          ),
          const SizedBox(height: 6),
          if (latest.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 26),
              child: Column(
                children: [
                  Icon(
                    Icons.inbox_rounded,
                    size: 30,
                    color: AppUi.textSecondary(context),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'لا توجد حركات مسجّلة بعد',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            )
          else
            ...latest.map((t) {
              final color = AppUi.tone(context, _colorFor(t.type));
              final title = (t.beneficiary?.trim().isNotEmpty ?? false)
                  ? t.beneficiary!.trim()
                  : t.type;
              final cancelled =
                  t.movementState == 'ملغية' || t.status == 'الغاء';

              return Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AppUi.sunken(context), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppUi.border(context))),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppDims.radiusSm),
                      ),
                      child: Icon(_iconFor(t.type), color: color, size: 16),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppUi.textPrimary(context),
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              decoration: cancelled
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          Text(
                            '${t.type} • ${_time(t.createdAt)} • ${cancelled ? "ملغية" : t.status}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppUi.textSecondary(context),
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${t.amount.toStringAsFixed(2)} ${currencies[t.currencyId] ?? ""}',
                      style: TextStyle(
                        color: cancelled
                            ? AppUi.textSecondary(context)
                            : AppUi.textPrimary(context),
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        decoration:
                            cancelled ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ],
                ),
              );
            }),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _LowBalancesCard extends StatelessWidget {
  final List<CurrencyCashSummary> summaries;
  final Map<int, double> minBals;

  const _LowBalancesCard({required this.summaries, required this.minBals});

  String _fmt(double d) =>
      d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    // الأرصدة المنخفضة فقط: سالب، أو دون الحد الأدنى المحفوظ.
    final lows = <CurrencyCashSummary>[];
    for (final s in summaries) {
      final min = minBals[s.currency.id] ?? 0;
      if (s.currentTotal < 0 || (min > 0 && s.currentTotal < min)) {
        lows.add(s);
      }
    }
    lows.sort((a, b) => a.currentTotal.compareTo(b.currentTotal));

    return TimaPanel(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TimaSectionTitle(
            icon: Icons.trending_down_rounded,
            title: 'الأرصدة المنخفضة',
            subtitle: lows.isEmpty
                ? 'لا توجد عملات تحت الحد الأدنى'
                : '${lows.length} عملة تحتاج تمويناً',
            trailing: TextButton(
              onPressed: () => TimaNav.open(context, '/cashbox'),
              child: const Text('التفاصيل'),
            ),
          ),
          const SizedBox(height: 10),
          if (lows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Column(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    size: 30,
                    color: AppUi.tone(context, AppColors.success),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'كل الأرصدة ضمن الحدود الآمنة ✓',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'اضبط حدود التنبيه من الإعدادات ← الإشعارات',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppUi.textSecondary(context),
                    ),
                  ),
                ],
              ),
            )
          else
            ...lows.map((s) {
              final min = minBals[s.currency.id] ?? 0;
              final severe = s.currentTotal < 0;
              final color = AppUi.tone(
                context,
                severe ? AppColors.error : AppColors.warning,
              );
              final after = s.afterDeliveryTotal;

              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 5.5),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: color.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        s.currency.code,
                        style: TextStyle(
                          color: color,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppUi.textSecondary(context),
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            min > 0
                                ? 'الحد الأدنى: ${_fmt(min)}'
                                : 'الرصيد بالسالب',
                            style: TextStyle(
                              color: color,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _fmt(s.currentTotal),
                          style: TextStyle(
                            color: color,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'بعد التسليم: ${_fmt(after)}',
                          style: TextStyle(
                            color: AppUi.textSecondary(context),
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

/// Branded overview, independent of transaction calculations.
class _FinAxisDashboardHero extends StatelessWidget {
  final String employee;
  final int today;
  final int pending;
  const _FinAxisDashboardHero({required this.employee, required this.today, required this.pending});
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF0B1B2D), Color(0xFF173652)], begin: Alignment.topRight, end: Alignment.bottomLeft),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFD4AF58).withValues(alpha: .45)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('FinAxis  /  FINANCE AXIS', style: TextStyle(color: Color(0xFFD4AF58), fontSize: 12, letterSpacing: 1.4, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            const Text('مركز التحكم المالي', style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('مرحباً، $employee', style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 15)),
            Text('${now.year}/${now.month}/${now.day}', style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12)),
          ])),
          const Icon(Icons.account_balance_wallet_outlined, size: 48, color: Color(0xFFD4AF58)),
        ]),
        const SizedBox(height: 20),
        const Divider(color: Color(0xFF40536A)),
        const SizedBox(height: 10),
        Wrap(spacing: 24, runSpacing: 12, children: [
          Text('حركات اليوم: $today', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          Text('بانتظار التسليم: $pending', style: const TextStyle(color: Color(0xFFF5DF9A), fontWeight: FontWeight.w600)),
          TextButton(onPressed: () => TimaNav.open(context, '/records'), child: const Text('سجل الحركات', style: TextStyle(color: Color(0xFFF5DF9A)))),
        ]),
      ]),
    );
  }
}

class _FinAxisQuickActions extends StatelessWidget {
  const _FinAxisQuickActions();
  @override
  Widget build(BuildContext context) {
    final actions = <(String, IconData, String)>[
      ('تسليم', Icons.outbox_rounded, '/add_delivery'),
      ('استلام', Icons.move_to_inbox_rounded, '/add_receive'),
      ('حوالة مرسلة', Icons.send_rounded, '/add_sent'),
      ('صرف العملات', Icons.currency_exchange_rounded, '/add_exchange'),
    ];
    return TimaPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const TimaSectionTitle(icon: Icons.bolt_rounded, title: 'العمليات السريعة', subtitle: 'ابدأ حركة مالية جديدة'),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 230, mainAxisExtent: 80, crossAxisSpacing: 10, mainAxisSpacing: 10),
          itemCount: actions.length,
          itemBuilder: (context, i) {
            final action = actions[i];
            return OutlinedButton(
              onPressed: () => TimaNav.open(context, action.$3),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(action.$2, color: AppUi.tone(context, AppColors.brandGold)),
                const SizedBox(height: 6),
                Text(action.$1, textAlign: TextAlign.center),
              ]),
            );
          },
        ),
      ]),
    );
  }
}

class _FinAxisCurrencyOverview extends StatelessWidget {
  final List<CurrencyCashSummary> summaries;
  const _FinAxisCurrencyOverview({required this.summaries});
  @override
  Widget build(BuildContext context) {
    return TimaPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TimaSectionTitle(icon: Icons.account_balance_wallet_outlined, title: 'أرصدة العملات', subtitle: 'الرصيد الحالي والمتوقع بعد التسليم', trailing: TextButton(onPressed: () => TimaNav.open(context, '/cashbox'), child: const Text('الصندوق'))),
        const SizedBox(height: 12),
        if (summaries.isEmpty) const Text('لم تتم إضافة عملات بعد'),
        GridView.builder(
          shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 280, mainAxisExtent: 145, crossAxisSpacing: 12, mainAxisSpacing: 12),
          itemCount: summaries.length,
          itemBuilder: (context, i) {
            final s = summaries[i];
            return Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: AppUi.surface(context), borderRadius: BorderRadius.circular(14), border: Border.all(color: AppUi.border(context))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.currency.code, style: TextStyle(color: AppUi.tone(context, AppColors.brandGold), fontWeight: FontWeight.w800)),
                Text(s.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                const Spacer(),
                FittedBox(fit: BoxFit.scaleDown, child: Text(s.currentTotal.toStringAsFixed(2), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: s.currentTotal < 0 ? AppColors.error : AppUi.textPrimary(context)))),
                Text('بعد التسليم: ${s.afterDeliveryTotal.toStringAsFixed(2)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppUi.textSecondary(context), fontSize: 12)),
              ]),
            );
          },
        ),
      ]),
    );
  }
}

class _FinAxisMetricCard extends StatelessWidget {
  final String label, value, caption;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _FinAxisMetricCard({required this.label, required this.value, required this.caption, required this.icon, required this.color, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final tone = AppUi.tone(context, color);
    return Material(
      color: AppUi.surface(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: AppUi.border(context))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Container(width: 40, height: 40, decoration: BoxDecoration(color: tone.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: tone)),
          const SizedBox(width: 10),
          Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppUi.textSecondary(context), fontSize: 12)),
            FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppUi.textPrimary(context)))),
            Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppUi.textSecondary(context), fontSize: 11)),
          ])),
        ]),
      )),
    );
  }
}
