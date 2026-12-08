import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/storage/app_database.dart';
import '../../../core/storage/device_settings.dart';
import '../../../core/services/app_sound.dart';
import '../../../core/services/whatsapp_service.dart';
import '../../../core/utils/currency_denoms.dart';
import '../../../core/utils/password_hash.dart';
import '../../../core/services/telegram_config.dart';
import '../../../core/services/telegram_notifier.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../shell/shell_scope.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/receipt_settings_card.dart';
import '../cashbox/currency_editor_page.dart';

class SettingsPage extends StatefulWidget {
  final AppDatabase db;
  final User user;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  const SettingsPage({
    super.key,
    required this.db,
    required this.user,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late Future<List<Currency>> _currenciesFuture;
  late Future<List<User>> _usersFuture;
  late User _currentUser;

  /// القسم المختار في القائمة الجانبية.
  int _sectionIndex = 0;

  // ---- تفضيلات تنبيهات الصندوق ----
  bool _alertsEnabled = true;
  bool _alertEmptyDenom = true;
  bool _alertViaTg = false;
  bool _denomsEnabled = true;
  final Map<int, TextEditingController> _minCtrl = {};

  // ---- تخصيصات واجهة واتساب ----
  bool _whatsBackground = true;
  bool _whatsHover = true;
  String _whatsSidePref = 'right';
  double _whatsWidth = 550;

  @override
  void initState() {
    super.initState();
    _currentUser = widget.user;
    _currenciesFuture = widget.db.getAllCurrencies();
    _usersFuture = widget.db.getAllUsers();
    _loadAlertPrefs();
  }

  @override
  void dispose() {
    for (final c in _minCtrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAlertPrefs() async {
    final enabled = await DeviceSettings.alertsEnabled();
    final empty = await DeviceSettings.alertOnEmptyDenom();
    final tg = await DeviceSettings.alertViaTelegram();
    final denoms = await DeviceSettings.denomsEnabled();
    final mins = await DeviceSettings.allMinBalances();
    final whatsBg = await DeviceSettings.whatsappBackground();
    final whatsHover = await DeviceSettings.whatsappHoverExpand();
    final whatsSide = await DeviceSettings.whatsappSide();
    final whatsWidth = await DeviceSettings.whatsappWidth();
    if (!mounted) return;
    setState(() {
      _alertsEnabled = enabled;
      _alertEmptyDenom = empty;
      _alertViaTg = tg;
      _denomsEnabled = denoms;
      _whatsBackground = whatsBg;
      _whatsHover = whatsHover;
      _whatsSidePref = whatsSide;
      _whatsWidth = whatsWidth;
      for (final c in _minCtrl.values) {
        c.dispose();
      }
      _minCtrl.clear();
      mins.forEach((id, v) {
        _minCtrl[id] = TextEditingController(
          text: v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v',
        );
      });
    });
  }

  Future<void> _saveMinBalance(int currencyId) async {
    final raw = _minCtrl[currencyId]?.text.trim() ?? '';
    final value = double.tryParse(raw) ?? 0;
    await DeviceSettings.setMinBalanceFor(currencyId, value);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          value <= 0
              ? 'تم إيقاف تنبيه الحد الأدنى لهذه العملة'
              : 'تم حفظ الحد الأدنى: $value',
        ),
      ),
    );
  }

  Future<void> _refreshData() async {
    final freshUser = await widget.db.getUserById(_currentUser.id);
    setState(() {
      if (freshUser != null) {
        _currentUser = freshUser;
      }
      _currenciesFuture = widget.db.getAllCurrencies();
      _usersFuture = widget.db.getAllUsers();
    });
  }

  Future<void> _changePassword() async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("تغيير كلمة المرور"),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            obscureText: true,
            decoration: const InputDecoration(labelText: "كلمة المرور الجديدة"),
            validator: (v) => v == null || v.trim().length < 4
                ? "كلمة المرور يجب أن لا تقل عن 4 رموز"
                : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("إلغاء"),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(context, true);
              }
            },
            child: const Text("تغيير"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final newPass = controller.text.trim();
      await widget.db.customStatement(
        'UPDATE users SET password = ? WHERE id = ?',
        [PasswordHash.encode(newPass), _currentUser.id],
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("تم تغيير كلمة المرور بنجاح")),
      );
      _refreshData();
    }
  }

  // --- Currencies Management Actions ---
  /// الإضافة والتعديل تمرّان عبر صفحة مخصّصة أنيقة بدل الحوار المزدحم.
  Future<void> _addOrEditCurrency({Currency? currency}) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        // اسم المسار يُبقي العنوان الثابت في الغلاف صحيحاً.
        settings: const RouteSettings(name: '/add_currency'),
        builder: (_) =>
            CurrencyEditorPage(db: widget.db, currency: currency),
      ),
    );
    if (changed == true) _refreshData();
  }

  Future<void> _deleteCurrency(Currency currency) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("حذف العملة"),
        content: Text(
          "هل أنت متأكد من حذف العملة (${currency.code})؟ قد يؤدي هذا إلى أخطاء إذا كانت مرتبطة بحركات مالية.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("إلغاء"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text("حذف نهائي"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await widget.db.deleteCurrency(currency.id);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("تم حذف العملة")));
      _refreshData();
    }
  }

  // --- User management ---
  Future<void> _addNewUser() async {
    final usernameController = TextEditingController();
    final passwordController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final selectedOffice = _currentUser.branch;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text("تسجيل مستخدم جديد"),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: usernameController,
                    decoration: const InputDecoration(
                      labelText: "اسم المستخدم",
                    ),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? "مطلوب" : null,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: passwordController,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: "كلمة المرور"),
                    validator: (v) => v == null || v.trim().length < 4
                        ? "مطلوب 4 رموز على الأقل"
                        : null,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("إلغاء"),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(context, true);
                }
              },
              child: const Text("إنشاء حساب"),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      await widget.db.insertUser(
        UsersCompanion.insert(
          username: usernameController.text.trim(),
          password: PasswordHash.encode(passwordController.text.trim()),
          branch: selectedOffice,
          role: const drift.Value('user'),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("تم تسجيل الحساب بنجاح")));
      _refreshData();
    }
  }

  Future<void> _deleteUser(User user) async {
    if (user.id == _currentUser.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("لا يمكنك حذف حسابك الحالي!")),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("حذف حساب المستخدم"),
        content: Text("هل أنت متأكد من حذف الحساب (${user.username}) نهائيًا؟"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("إلغاء"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text("حذف"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await widget.db.customStatement('DELETE FROM users WHERE id = ?', [
        user.id,
      ]);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("تم حذف حساب المستخدم")));
      _refreshData();
    }
  }

  // --- Maintenance actions: Database Reset / Backup ---
  Future<void> _resetDatabase() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("⚠️ إعادة تهيئة الحركات والأرصدة"),
        content: const Text(
          "تنبيه هام! سيحذف هذا الخيار جميع الحركات والتعديلات المسجلة، ويصفّر "
          "فئات الصناديق (مخزون الأوراق) نهائياً — مع إبقاء العملات وحسابات "
          "المستخدمين والإعدادات. هل تريد الاستمرار؟",
          style: TextStyle(color: AppColors.error),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("إلغاء"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text("إعادة تهيئة كاملة"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await widget.db.customStatement('DELETE FROM edits');
      await widget.db.customStatement('DELETE FROM transactions');
      await CurrencyDenoms.clearAllStock();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("تم حذف الحركات والتعديلات وتصفير فئات الصناديق"),
        ),
      );
      _refreshData();
    }
  }

  /// حذف كل البيانات وإعادة التطبيق من الصفر (يبقي حسابات المستخدمين فقط).
  Future<void> _wipeAllData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("🗑️ حذف البيانات بالكامل"),
        content: const Text(
          "تحذير أخير! سيحذف هذا الخيار كل شيء ويعيد التطبيق من الصفر: جميع "
          "الحركات والتعديلات، فئات الصناديق، كل العملات، كل حسابات المستخدمين "
          "(حتى حسابك)، وإعدادات الطباعة والإيصال وتيليغرام والمطابقات. ستُعاد "
          "تشغيل التطبيق من جديد كأنه تثبيت جديد. لا يمكن التراجع — يُنصح بأخذ "
          "نسخة احتياطية أولاً. هل تريد الاستمرار؟",
          style: TextStyle(color: AppColors.error),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("إلغاء"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text("حذف كل البيانات"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      // 1) كل البيانات من قاعدة البيانات (بما فيها المستخدمون والعملات).
      await widget.db.customStatement('DELETE FROM edits');
      await widget.db.customStatement('DELETE FROM transactions');
      await widget.db.customStatement('DELETE FROM currencies');
      await widget.db.customStatement('DELETE FROM users');
      // 2) فئات الصناديق + كل الإعدادات (طباعة/إيصال/تيليغرام/مطابقات/
      //    المكتب/المستخدم المتذكَّر) ليعود التطبيق كشاشة إعداد أولى.
      final data = await DeviceSettings.readAll();
      data.removeWhere((key, _) => key.startsWith('bill_count_'));
      data.remove('reconciliations');
      data.remove('reconciliationSelection');
      data.remove('telegramBotToken');
      data.remove('telegramChatId');
      data.remove('defaultPrinterName');
      data.remove('receiptSettings');
      data.remove('rememberedUserId');
      data.remove('officeName');
      data.remove('officeSetupCompleted');
      data.remove('officeSetupCompletedAt');
      await DeviceSettings.writeAll(data);
      if (!mounted) return;
      // إعادة تشغيل التطبيق فعلياً — يُغلق ويشتغل من جديد كأنه تثبيت جديد.
      try {
        await Process.start(
          Platform.resolvedExecutable,
          const [],
          mode: ProcessStartMode.detached,
        );
        exit(0);
      } catch (_) {
        // بديل عند فشل إعادة التشغيل: العودة إلى شاشة الإعداد الأولى.
        if (mounted) {
          Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
        }
      }
    }
  }

  Future<void> _backupDatabase() async {
    final directory = await FilePicker.getDirectoryPath(
      dialogTitle: 'اختر مجلد حفظ النسخة الاحتياطية',
    );
    if (directory == null || !mounted) return;

    try {
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
      final database = await AppDatabase.databaseFile();
      final settings = await DeviceSettings.settingsFileForBackup();
      final separator = Platform.pathSeparator;
      final backupFiles = <File>[];
      if (await database.exists()) {
        backupFiles.add(
          await database.copy(
            '$directory${separator}tima_backup_$stamp.sqlite',
          ),
        );
      }
      if (await settings.exists()) {
        backupFiles.add(
          await settings.copy(
            '$directory${separator}tima_settings_$stamp.json',
          ),
        );
      }
      final telegramConfigured = await TelegramNotifier.isConfigured();
      final telegramSent = telegramConfigured && backupFiles.isNotEmpty
          ? (await Future.wait(
              backupFiles.map(
                (file) => TelegramNotifier.sendBackupFile(
                  file,
                  caption: 'نسخة احتياطية من تيما المالي — $stamp',
                ),
              ),
            )).every((sent) => sent)
          : false;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            telegramConfigured
                ? (telegramSent
                      ? 'تم حفظ النسخة وإرسالها إلى تيليغرام'
                      : 'تم حفظ النسخة محلياً، وتعذر إرسالها إلى تيليغرام')
                : 'تم حفظ النسخة في: $directory — اربط تيليغرام لإرسالها تلقائياً',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إنشاء النسخة الاحتياطية: $e')),
      );
    }
  }

  /// ربط بوت تيليغرام برمز التحقق فقط — رمز البوت مدمج مشفَّراً في الكود،
  /// ورقم المحادثة لا يُطلب أبداً: يرسله البوت تلقائياً عند كتابة /start.
  Future<void> _configureTelegram() async {
    final codeController = TextEditingController();
    final linked = await TelegramNotifier.isConfigured();
    if (!mounted) return;

    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppDims.radiusLg),
          ),
          title: Row(
            children: [
              const Icon(Icons.telegram_rounded, color: AppColors.info),
              const SizedBox(width: 8),
              const Expanded(child: Text('ربط بوت تيليغرام')),
              if (linked)
                const TimaStatusPill(
                  label: 'مربوط ✓',
                  color: AppColors.success,
                  icon: Icons.check_circle_rounded,
                ),
            ],
          ),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // صورة QR + الرابط المباشر للبوت.
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppUi.sunken(dialogContext),
                    borderRadius: BorderRadius.circular(AppDims.radius),
                    border: Border.all(color: AppUi.border(dialogContext)),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(
                          TelegramConfig.qrAsset,
                          width: 132,
                          height: 132,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'امسح الرمز أو افتح الرابط',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: AppUi.textPrimary(dialogContext),
                              ),
                            ),
                            const SizedBox(height: 6),
                            SelectableText(
                              TelegramConfig.botLink,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.info,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '1) افتح البوت واكتب /start\n'
                              '2) سيرسل لك «رمز الربط» تلقائياً\n'
                              '3) ألصقه في خانة رمز التحقق',
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.7,
                                color: AppUi.textSecondary(dialogContext),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: codeController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'رمز التحقق',
                    hintText: 'ألصق رمز الربط الذي أرسله البوت',
                    prefixIcon: Icon(Icons.password_rounded),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(dialogContext),
              child: const Text('إغلاق'),
            ),
            FilledButton.icon(
                  onPressed: busy
                  ? null
                  : () async {
                      // يُلتقط قبل أي await لتفادي استخدام السياق بعده.
                      final messenger = ScaffoldMessenger.of(context);
                      setDialogState(() => busy = true);
                      final ok = await TelegramNotifier.linkWithCode(
                        codeController.text,
                      );
                      if (!dialogContext.mounted) return;
                      setDialogState(() => busy = false);
                      if (ok) {
                        Navigator.pop(dialogContext);
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text('تم ربط البوت بنجاح ✓'),
                            backgroundColor: AppColors.success,
                          ),
                        );
                        _refreshData();
                      } else {
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text(
                              'تعذر الربط — تأكد من نسخ رمز الربط كاملاً',
                            ),
                            backgroundColor: AppColors.error,
                          ),
                        );
                      }
                    },
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.link_rounded, size: 18),
              label: const Text('ربط'),
            ),
          ],
        ),
      ),
    );
    codeController.dispose();
    if (!mounted) return;
    _refreshData();
  }

  static const List<(IconData, String)> _sections = [
    (Icons.person_rounded, 'الحساب'),
    (Icons.palette_rounded, 'المظهر'),
    (Icons.notifications_active_rounded, 'الإشعارات والتنبيهات'),
    (Icons.chat_rounded, 'واجهة واتساب'),
    (Icons.receipt_long_rounded, 'الإيصال والطباعة'),
    (Icons.currency_exchange_rounded, 'العملات والفئات'),
    (Icons.supervised_user_circle_rounded, 'حسابات الموظفين'),
    (Icons.settings_backup_restore_rounded, 'البيانات والنسخ'),
    (Icons.info_rounded, 'حول التطبيق'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: timaMaybeAppBar(context, title: "الإعدادات"),
      body: TimaPageBackground(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 820;

            final content = Expanded(
              child: Scrollbar(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 16,
                  ),
                  child: TimaContentWidth(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _sectionBody(context),
                    ),
                  ),
                ),
              ),
            );

            if (!wide) {
              return Column(
                children: [
                  _navHorizontal(context),
                  content,
                ],
              );
            }

            return Column(
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 248,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: ListView(
                            padding: const EdgeInsets.only(bottom: 16),
                            children: [
                              for (var i = 0; i < _sections.length; i++)
                                _navItem(context, i),
                            ],
                          ),
                        ),
                      ),
                      VerticalDivider(width: 1, color: AppUi.border(context)),
                      content,
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ---- قائمة الأقسام ----

  Widget _navItem(BuildContext context, int i) {
    final selected = i == _sectionIndex;
    final (icon, label) = _sections[i];
    final accent = AppUi.accent(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Material(
        color: selected ? accent.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(AppDims.radiusSm),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppDims.radiusSm),
          onTap: () => setState(() => _sectionIndex = i),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected ? accent : AppUi.textSecondary(context),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected ? accent : AppUi.textPrimary(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navHorizontal(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        horizontal: AppDims.pagePadding,
        vertical: 10,
      ),
      child: Row(
        children: [
          for (var i = 0; i < _sections.length; i++) ...[
            ChoiceChip(
              avatar: Icon(_sections[i].$1, size: 16),
              label: Text(_sections[i].$2),
              visualDensity: VisualDensity.compact,
              selected: i == _sectionIndex,
              onSelected: (_) => setState(() => _sectionIndex = i),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  // ---- أجسام الأقسام ----

  List<Widget> _sectionBody(BuildContext context) {
    switch (_sectionIndex) {
      case 1:
        return _appearanceSection(context);
      case 2:
        return _alertsSection(context);
      case 3:
        return _whatsappSection(context);
      case 4:
        return const [SizedBox(height: 4), ReceiptSettingsCard()];
      case 5:
        return _currenciesSection(context);
      case 6:
        return _usersSection(context);
      case 7:
        return _dataSection(context);
      case 8:
        return _aboutSection(context);
      default:
        return _accountSection(context);
    }
  }

  Widget _sectionHeader(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icon, size: 20, color: AppUi.accent(context)),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: AppUi.textSecondary(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _accountSection(BuildContext context) {
    return [
      _sectionHeader(context, Icons.person_rounded, 'الحساب', 'بياناتك وكلمة المرور'),
      Card(
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.badge_rounded, size: 20),
              title: const Text("اسم المستخدم"),
              subtitle: Text(_currentUser.username),
            ),
            ListTile(
              leading: const Icon(Icons.store, size: 20),
              title: const Text("مكتب العمل الحالي"),
              subtitle: Text(_currentUser.branch),
            ),
            ListTile(
              leading: const Icon(Icons.lock, size: 20),
              title: const Text("كلمة المرور"),
              subtitle: const Text("••••••••"),
              trailing: FilledButton.tonal(
                onPressed: _changePassword,
                child: const Text("تغيير كلمة المرور"),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.security, size: 20),
              title: const Text("نوع الحساب"),
              subtitle: Text(
                _currentUser.role == "admin" ? "مدير" : "موظف",
              ),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _appearanceSection(BuildContext context) {
    return [
      _sectionHeader(context, Icons.palette_rounded, 'المظهر', 'السمة والأصوات'),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "سمة التطبيق",
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(
                      value: ThemeMode.system,
                      icon: Icon(Icons.brightness_auto),
                      label: Text("النظام"),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      icon: Icon(Icons.light_mode),
                      label: Text("فاتح"),
                    ),
                    ButtonSegment(
                      value: ThemeMode.dark,
                      icon: Icon(Icons.dark_mode),
                      label: Text("داكن"),
                    ),
                  ],
                  selected: {widget.themeMode},
                  onSelectionChanged: (value) {
                    widget.onThemeModeChanged(value.first);
                  },
                ),
              ),
              const Divider(height: 26),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: AppSound.enabled,
                onChanged: (v) async {
                  await AppSound.setEnabled(v);
                  if (v) AppSound.play(TimaSound.success);
                  if (context.mounted) setState(() {});
                },
                secondary: Icon(
                  AppSound.enabled
                      ? Icons.volume_up_rounded
                      : Icons.volume_off_rounded,
                  color: AppUi.accent(context),
                ),
                title: const Text(
                  'أصوات التطبيق',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: const Text(
                  'نغمة تنبيه عند ظهور تحذير الأرصدة، ونغمات النجاح والخطأ',
                ),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _alertsSection(BuildContext context) {
    return [
      _sectionHeader(
        context,
        Icons.notifications_active_rounded,
        'الإشعارات والتنبيهات',
        'تنبيهات الصندوق: الرصيد المنخفض ونفاد الفئات',
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _alertsEnabled,
                onChanged: (v) async {
                  await DeviceSettings.setAlertsEnabled(v);
                  if (mounted) setState(() => _alertsEnabled = v);
                },
                secondary: Icon(
                  _alertsEnabled
                      ? Icons.notifications_active_rounded
                      : Icons.notifications_off_rounded,
                  color: AppUi.accent(context),
                ),
                title: const Text(
                  'تفعيل تنبيهات الصندوق',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: const Text(
                  'فحص تلقائي كل 30 ثانية مع إشعار صوتي ورسالة وجرس في الأعلى',
                ),
              ),
              const Divider(height: 20),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _alertEmptyDenom,
                onChanged: _alertsEnabled
                    ? (v) async {
                        await DeviceSettings.setAlertOnEmptyDenom(v);
                        if (mounted) setState(() => _alertEmptyDenom = v);
                      }
                    : null,
                secondary: const Icon(
                  Icons.money_off_rounded,
                  color: AppColors.warning,
                ),
                title: const Text(
                  'تنبيه عند نفاد فئة',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: const Text(
                  'يذكّرك عندما تصل كمية فئة من الفئات إلى صفر في أي صندوق',
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _alertViaTg,
                onChanged: _alertsEnabled
                    ? (v) async {
                        await DeviceSettings.setAlertViaTelegram(v);
                        if (mounted) setState(() => _alertViaTg = v);
                        if (v &&
                            !await TelegramNotifier.isConfigured() &&
                            mounted) {
                          _configureTelegram();
                        }
                      }
                    : null,
                secondary: const Icon(
                  Icons.send_rounded,
                  color: AppColors.info,
                ),
                title: const Text(
                  'إرسال التنبيهات إلى تيليغرام',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: const Text(
                  'يرسل التنبيه إلى البوت المرتبط — يتطلب ربط تيليغرام',
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      _sectionHeader(
        context,
        Icons.trending_down_rounded,
        'حد الرصيد الأدنى',
        'ينبّهك عندما ينزل الرصيد تحت الحد لكل عملة — 0 يعني الإيقاف',
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FutureBuilder<List<Currency>>(
            future: _currenciesFuture,
            builder: (context, snapshot) {
              final currencies = snapshot.data ?? [];
              if (!snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(),
                );
              }
              if (currencies.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text("لا يوجد عملات مسجلة"),
                );
              }
              return Column(
                children: currencies.map((c) {
                  final ctrl = _minCtrl.putIfAbsent(
                    c.id,
                    () => TextEditingController(),
                  );
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 16,
                          backgroundColor: AppColors.brandGold.withValues(
                            alpha: 0.12,
                          ),
                          child: Text(
                            c.code,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 10,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: ctrl,
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: 'الحد الأدنى ${c.code}',
                              hintText: '0',
                              helperText: 'اتركه 0 للإيقاف',
                            ),
                            onSubmitted: (_) => _saveMinBalance(c.id),
                          ),
                        ),
                        IconButton(
                          tooltip: 'حفظ الحد',
                          onPressed: () => _saveMinBalance(c.id),
                          icon: const Icon(
                            Icons.save_rounded,
                            color: AppColors.success,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ),
      ),
    ];
  }

  // ---- قسم تخصيصات واجهة واتساب ----

  List<Widget> _whatsappSection(BuildContext context) {
    return [
      _sectionHeader(
        context,
        Icons.chat_rounded,
        'واجهة واتساب',
        'تخصيص لوحة واتساب ويب داخل التطبيق',
      ),
      Card(
        child: SwitchListTile(
          secondary: Icon(
            Icons.sync_rounded,
            color: _whatsBackground
                ? const Color(0xFF25D366)
                : AppColors.neutral500,
          ),
          title: const Text(
            'مزامنة واتساب في الخلفية',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            _whatsBackground
                ? 'يعمل واتساب في الخلفية منذ تشغيل التطبيق — يفتح فوراً عند الطلب وتصل الرسائل حتى واللوحة مغلقة'
                : 'يُحمَّل واتساب عند فتح اللوحة فقط، ويُغلق عند إغلاقها',
          ),
          value: _whatsBackground,
          onChanged: (v) async {
            await DeviceSettings.saveWhatsappBackground(v);
            if (!v) {
              // إيقاف المزامنة يُغلق المحرك فوراً.
              await WhatsAppService.release();
            } else {
              WhatsAppService.preloadIfEnabled();
            }
            if (mounted && context.mounted) {
              setState(() => _whatsBackground = v);
              ShellScope.of(context).reloadWhatsPrefs?.call();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    v
                        ? 'تم تفعيل مزامنة واتساب في الخلفية'
                        : 'تم إيقاف المزامنة في الخلفية',
                  ),
                ),
              );
            }
          },
        ),
      ),
      const SizedBox(height: 10),
      Card(
        child: SwitchListTile(
          secondary: Icon(
            Icons.open_with_rounded,
            color: _whatsHover ? AppColors.ocean : AppColors.neutral500,
          ),
          title: const Text(
            'التكبير عند مرور المؤشر',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            _whatsHover
                ? 'عند اقتراب المؤشر من الفاصل يتوسّع الجانب الذي يشير إليه — واتساب أو التطبيق — بحركة سلسة'
                : 'موقوف — يبقى العرض كما ضبطته بالسحب',
          ),
          value: _whatsHover,
          onChanged: (v) async {
            await DeviceSettings.saveWhatsappHoverExpand(v);
            if (mounted && context.mounted) {
              setState(() => _whatsHover = v);
              // تطبيق فوري — يتوقف أثر المرور في الحال عند التعطيل.
              ShellScope.of(context).reloadWhatsPrefs?.call();
            }
          },
        ),
      ),
      const SizedBox(height: 10),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TimaSectionTitle(
                icon: Icons.tune_rounded,
                title: 'الجهة والعرض',
                subtitle: 'أين تظهر اللوحة وكم تأخذ من عرض الشاشة',
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text(
                    'الجهة',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 12),
                  ChoiceChip(
                    label: const Text('على اليمين'),
                    selected: _whatsSidePref == 'right',
                    onSelected: (_) => _applyWhatsSide('right'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('على اليسار'),
                    selected: _whatsSidePref == 'left',
                    onSelected: (_) => _applyWhatsSide('left'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('العرض', style: TextStyle(fontWeight: FontWeight.w700)),
                  Expanded(
                    child: Slider(
                      value: _whatsWidth.clamp(320.0, 900.0),
                      min: 320,
                      max: 900,
                      divisions: 12,
                      label: '${_whatsWidth.round()} بكسل',
                      onChanged: (v) => setState(() => _whatsWidth = v),
                      onChangeEnd: (v) {
                        DeviceSettings.saveWhatsappWidth(v);
                        ShellScope.of(context).reloadWhatsPrefs?.call();
                      },
                    ),
                  ),
                  Text(
                    '${_whatsWidth.round()} بكسل',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppUi.textSecondary(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'يمكنك أيضاً سحب الفاصل بين اللوحة والتطبيق لتغيير العرض مباشرة، '
                'ويُطوى القائمة الجانبية تلقائياً عند فتح اللوحة.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppUi.textSecondary(context),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 10),
      Card(
        child: ListTile(
          leading: const Icon(Icons.open_in_new_rounded, color: AppColors.info),
          title: const Text('فتح واتساب ويب الآن'),
          subtitle: const Text('يفتح اللوحة في الغلاف مباشرة'),
          trailing: const Icon(Icons.chevron_left_rounded),
          onTap: () {
            // اللوحة تظهر بجانب الإعدادات مباشرة — لا حاجة للتنقل.
            ShellScope.of(context).openWhatsApp?.call();
          },
        ),
      ),
    ];
  }

  void _applyWhatsSide(String side) {
    setState(() => _whatsSidePref = side);
    DeviceSettings.saveWhatsappSide(side);
    ShellScope.of(context).applyWhatsSide?.call(side);
  }

  /// واجهة تسجيل الفئات لكل عملة — تظهر عند تفعيل «نظام الفئات» ليعيد
  /// المستخدم إدخال عدد الأوراق (الجرد) لكل فئة في كل عملة.
  Future<bool?> _showDenomsRegistration() async {
    final currencies = await widget.db.getAllCurrencies();
    if (!mounted) return false;
    if (currencies.isEmpty) return true;

    // (العملة، مبدّلات العدّ لكل فئة) — تُملأ بالقيمة الحالية للمخزون.
    final rows = <(Currency, Map<double, TextEditingController>)>[];
    for (final c in currencies) {
      final stock = await CurrencyDenoms.loadStock(c);
      rows.add((
        c,
        {
          for (final d in CurrencyDenoms.forCurrency(c))
            d: TextEditingController(text: '${stock[d] ?? 0}'),
        },
      ));
    }

    void disposeRows() {
      for (final (_, ctrls) in rows) {
        for (final ctrl in ctrls.values) {
          ctrl.dispose();
        }
      }
    }

    if (!mounted) return false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDims.radiusLg),
        ),
        title: const Row(
          children: [
            Icon(Icons.grid_view_rounded, color: AppColors.brandGreen),
            SizedBox(width: 8),
            Text('تسجيل فئات العملات'),
          ],
        ),
        content: SizedBox(
          width: 560,
          height: 440,
          child: Scrollbar(
            child: ListView(
              children: [
                Text(
                  'أدخل عدد الأوراق المتوفرة من كل فئة في الصندوق لكل عملة.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppUi.textSecondary(dialogContext),
                  ),
                ),
                const SizedBox(height: 12),
                for (final (currency, ctrls) in rows) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppUi.sunken(dialogContext),
                      borderRadius: BorderRadius.circular(AppDims.radius),
                      border: Border.all(color: AppUi.border(dialogContext)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.brandGreen.withValues(
                                  alpha: 0.12,
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                currency.code,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.brandGreen,
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                CurrencyDenoms.displayName(currency),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (final entry in ctrls.entries)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 74,
                                  child: Text(
                                    CurrencyDenoms.fmtDenom(entry.key),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(
                                    Icons.remove_circle_outline_rounded,
                                    size: 18,
                                    color: AppColors.error,
                                  ),
                                  onPressed: () {
                                    final n =
                                        int.tryParse(entry.value.text) ?? 0;
                                    if (n > 0) {
                                      entry.value.text = '${n - 1}';
                                    }
                                  },
                                ),
                                SizedBox(
                                  width: 64,
                                  child: TextField(
                                    controller: entry.value,
                                    textAlign: TextAlign.center,
                                    keyboardType: TextInputType.number,
                                    style: const TextStyle(fontSize: 12.5),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: '0',
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 8,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(
                                          AppDims.radiusSm,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(
                                    Icons.add_circle_outline_rounded,
                                    size: 18,
                                    color: AppColors.success,
                                  ),
                                  onPressed: () {
                                    final n =
                                        int.tryParse(entry.value.text) ?? 0;
                                    entry.value.text = '${n + 1}';
                                  },
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandGreen,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text('حفظ الفئات وتفعيل النظام'),
          ),
        ],
      ),
    );

    if (saved == true) {
      for (final (currency, ctrls) in rows) {
        final counts = <double, int>{};
        ctrls.forEach((denom, ctrl) {
          counts[denom] = int.tryParse(ctrl.text.trim()) ?? 0;
        });
        await CurrencyDenoms.setStock(currency, counts);
      }
    }
    disposeRows();
    return saved;
  }

  List<Widget> _currenciesSection(BuildContext context) {
    return [
      _sectionHeader(
        context,
        Icons.currency_exchange_rounded,
        'العملات والفئات',
        'إضافة وتعديل وحذف العملات وفئاتها الورقية',
      ),
      Card(
        child: SwitchListTile(
          secondary: Icon(
            Icons.grid_view_rounded,
            color: _denomsEnabled ? AppColors.brandGreen : AppColors.neutral500,
          ),
          title: const Text(
            'نظام الفئات',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            _denomsEnabled
                ? 'مفعّل — تُطلب فئات الأوراق مع كل حركة وتُرصد في الصندوق'
                : 'موقوف — تُسجَّل الحركات مباشرة دون حوار الفئات أو مخزون الأوراق',
          ),
          value: _denomsEnabled,
          onChanged: (v) async {
            // عند التفعيل: واجهة تسجيل الفئات لكل عملة قبل التشغيل.
            if (v) {
              final registered = await _showDenomsRegistration();
              if (registered != true) return;
            }
            // تحذير قبل الإيقاف: إعادة التفعيل لاحقاً تُلزمه تسجيل الفئات
            // من البداية لكل عملة.
            if (!mounted) return;
            if (!v) {
              final proceed = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppDims.radiusLg),
                  ),
                  title: const Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: AppColors.warning),
                      SizedBox(width: 8),
                      Text('إيقاف نظام الفئات؟'),
                    ],
                  ),
                  content: const Text(
                    'عند الإيقاف:\n'
                    '• تختفي الفئات من صفحة الصندوق وتتوقف عن التسجيل مع الحركات.\n'
                    '• تنبيه هام: إذا فعّلت النظام لاحقاً سيُطلب منك تسجيل فئات '
                    'كل عملة من البداية.\n\n'
                    'هل تريد المتابعة؟',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('إلغاء'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.warning,
                      ),
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('إيقاف الميزة'),
                    ),
                  ],
                ),
              );
              if (proceed != true) return;
            }
            await DeviceSettings.setDenomsEnabled(v);
            if (mounted && context.mounted) {
              setState(() => _denomsEnabled = v);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    v ? 'تم تفعيل نظام الفئات' : 'تم إيقاف نظام الفئات',
                  ),
                ),
              );
            }
          },
        ),
      ),
      const SizedBox(height: 10),
      Card(
        child: Column(
          children: [
            ListTile(
              leading: const Icon(
                Icons.add_circle,
                color: AppColors.brandGreen,
              ),
              title: const Text(
                "إضافة عملة جديدة",
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text("الرمز، الاسم، سعر الصرف، الفئات الورقية"),
              onTap: () => _addOrEditCurrency(),
            ),
            const Divider(height: 1),
            FutureBuilder<List<Currency>>(
              future: _currenciesFuture,
              builder: (context, snapshot) {
                final currencies = snapshot.data ?? [];
                if (!snapshot.hasData) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                  );
                }
                if (currencies.isEmpty) {
                  return const ListTile(
                    title: Text("لا يوجد عملات مسجلة"),
                  );
                }
                return Column(
                  children: currencies.map((currency) {
                    String cleanName = currency.name ?? "عملة غير معروفة";
                    String cleanDenoms = "100, 50, 20, 10, 5, 1";
                    if (currency.name != null &&
                        currency.name!.contains('|')) {
                      final parts = currency.name!.split('|');
                      cleanName = parts.first;
                      cleanDenoms = parts.last;
                    }
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppColors.brandGold.withValues(
                          alpha: 0.12,
                        ),
                        child: Text(
                          currency.code,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      title: Text(cleanName),
                      subtitle: Text(
                        "صرف: ${currency.rate} • الفئات: $cleanDenoms",
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.edit,
                              color: AppColors.ocean,
                            ),
                            onPressed: () =>
                                _addOrEditCurrency(currency: currency),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete,
                              color: AppColors.error,
                            ),
                            onPressed: () => _deleteCurrency(currency),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                );
              },
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _usersSection(BuildContext context) {
    return [
      _sectionHeader(
        context,
        Icons.supervised_user_circle_rounded,
        'حسابات الموظفين',
        'تسجيل حسابات جديدة أو حذفها',
      ),
      Card(
        child: Column(
          children: [
            ListTile(
              leading: const Icon(
                Icons.person_add,
                color: AppColors.brandGreen,
              ),
              title: const Text(
                "تسجيل مستخدم جديد",
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text("يُنشأ الحساب ضمن مكتبك الحالي"),
              onTap: _addNewUser,
            ),
            const Divider(height: 1),
            FutureBuilder<List<User>>(
              future: _usersFuture,
              builder: (context, snapshot) {
                final users = snapshot.data ?? [];
                if (!snapshot.hasData) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                  );
                }
                return Column(
                  children: users
                      .map(
                        (usr) => ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppColors.ocean.withValues(
                              alpha: 0.12,
                            ),
                            child: const Icon(
                              Icons.person,
                              color: AppColors.ocean,
                            ),
                          ),
                          title: Text(usr.username),
                          subtitle: Text("المكتب: ${usr.branch}"),
                          trailing: usr.id == _currentUser.id
                              ? const Chip(label: Text("أنت"))
                              : IconButton(
                                  icon: const Icon(
                                    Icons.delete,
                                    color: AppColors.error,
                                  ),
                                  onPressed: () => _deleteUser(usr),
                                ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _dataSection(BuildContext context) {
    return [
      _sectionHeader(
        context,
        Icons.settings_backup_restore_rounded,
        'البيانات والنسخ',
        'نسخ احتياطي وتيليغرام وصيانة',
      ),
      Card(
        child: Column(
          children: [
            ListTile(
              leading: const Icon(
                Icons.backup,
                color: AppColors.brandGreen,
              ),
              title: const Text("إنشاء نسخة احتياطية"),
              subtitle: const Text(
                "حفظ نسخة أمان من قاعدة البيانات محليًا",
              ),
              onTap: _backupDatabase,
            ),
            ListTile(
              leading: const Icon(
                Icons.send_rounded,
                color: AppColors.info,
              ),
              title: const Text('ربط بوت تيليغرام للنسخ الاحتياطي'),
              subtitle: const Text(
                'يرسل النسخة تلقائياً إلى البوت عند حفظها',
              ),
              onTap: _configureTelegram,
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(
                Icons.delete_forever,
                color: AppColors.error,
              ),
              title: const Text("إعادة تهيئة الحركات والأرصدة"),
              subtitle: const Text(
                "حذف الحركات والتعديلات وتصفير فئات الصناديق (يبقي العملات والحسابات)",
              ),
              onTap: _resetDatabase,
            ),
            ListTile(
              leading: const Icon(
                Icons.settings_backup_restore,
                color: AppColors.error,
              ),
              title: const Text("حذف البيانات بالكامل"),
              subtitle: const Text(
                "يعيد التطبيق من الصفر: الحركات والفئات والعملات والحسابات وكل الإعدادات",
              ),
              onTap: _wipeAllData,
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _aboutSection(BuildContext context) {
    return [
      _sectionHeader(context, Icons.info_rounded, 'حول التطبيق', 'معلومات النسخة'),
      Card(
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            children: [
              Text(
                "تطبيق تيما المالي v1.0.0",
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                "نظام محاسبي ذكي لإدارة العملات، الصناديق، والحركات المالية المتقدمة محليًا بشكل تفاعلي وآمن في سوريا.",
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ];
  }
}
