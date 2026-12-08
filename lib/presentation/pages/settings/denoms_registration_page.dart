import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/storage/app_database.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/cashbox_balance.dart';
import '../../../core/utils/currency_denoms.dart';
import '../../widgets/app_ui.dart';

/// صفحة تسجيل فئات الصناديق ذات الرصيد — تُفتح عند تفعيل نظام الفئات.
///
/// تعرض الصناديق التي فيها رصيد فقط، مع مبدّلات أنيقة لعدد الأوراق
/// من كل فئة، وحفظها في مخزون الفئات عند التأكيد.
class DenomsRegistrationPage extends StatefulWidget {
  final AppDatabase db;

  const DenomsRegistrationPage({super.key, required this.db});

  @override
  State<DenomsRegistrationPage> createState() => _DenomsRegistrationPageState();
}

class _DenomsRegistrationPageState extends State<DenomsRegistrationPage> {
  bool _loading = true;
  bool _saving = false;

  /// (العملة، مبدّلات العد لكل فئة، رصيد الصندوق).
  final List<(Currency, Map<double, TextEditingController>, double)> _rows =
      [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final summaries = await CashboxBalanceCalculator.calculate(widget.db);
    // الصناديق ذات الرصيد فقط — الأكبر أولاً.
    final withBalance = summaries.values
        .where((s) => s.currentTotal != 0)
        .toList()
      ..sort((a, b) => b.currentTotal.abs().compareTo(a.currentTotal.abs()));
    for (final s in withBalance) {
      final stock = await CurrencyDenoms.loadStock(s.currency);
      _rows.add((
        s.currency,
        {
          for (final d in CurrencyDenoms.forCurrency(s.currency))
            d: TextEditingController(text: '${stock[d] ?? 0}'),
        },
        s.currentTotal,
      ));
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    for (final (_, ctrls, _) in _rows) {
      for (final ctrl in ctrls.values) {
        ctrl.dispose();
      }
    }
    super.dispose();
  }

  String _fmt(double v) => NumberFormat('#,##0.###', 'en').format(v);

  Future<void> _save() async {
    setState(() => _saving = true);
    for (final (currency, ctrls, _) in _rows) {
      final counts = <double, int>{};
      ctrls.forEach((denom, ctrl) {
        counts[denom] = int.tryParse(ctrl.text.trim()) ?? 0;
      });
      await CurrencyDenoms.setStock(currency, counts);
    }
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppUi.surface(context),
      body: Column(
        children: [
          _buildHeader(context),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _rows.isEmpty
                    ? _buildEmpty(context)
                    : ListView(
                        padding: const EdgeInsets.only(top: 14, bottom: 12),
                        children: [
                          for (final (currency, ctrls, balance) in _rows)
                            _CurrencyDenomCard(
                              currency: currency,
                              balance: balance,
                              ctrls: ctrls,
                              fmt: _fmt,
                            ),
                        ],
                      ),
          ),
          if (_rows.isNotEmpty) _buildFooter(context),
        ],
      ),
    );
  }

  /// ترويسة متدرجة أنيقة — هوية بصرية عصرية للصفحة.
  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 26, 16, 22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.brandGreen, AppColors.brandGreenDark],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: const BorderRadius.vertical(
          bottom: Radius.circular(26),
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.brandGreen.withValues(alpha: 0.28),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context, false),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                tooltip: 'إلغاء',
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _loading ? '...' : '${_rows.length} صندوق',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.payments_rounded,
                  color: Colors.white,
                  size: 26,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'تسجيل فئات الصناديق',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'الصناديق التي فيها رصيد فقط — أدخل عدد الأوراق من كل فئة',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: const BoxDecoration(
                color: AppColors.brandGreenSoft,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.inbox_rounded,
                size: 42,
                color: AppColors.brandGreen,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'لا توجد صناديق برصيد حالياً',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            Text(
              'عند إيداع أول مبلغ في أي صندوق ستظهر فئاته هنا للتسجيل.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: AppUi.textSecondary(context),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.brandGreen,
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('تفعيل النظام دون تسجيل'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: BoxDecoration(
          color: AppUi.surface(context),
          border: Border(top: BorderSide(color: AppUi.border(context))),
        ),
        child: SizedBox(
          width: double.infinity,
          height: 50,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandGreen,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              textStyle: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w900,
              ),
            ),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check_circle_rounded, size: 20),
            label: const Text('حفظ الفئات وتفعيل النظام'),
          ),
        ),
      ),
    );
  }
}

/// بطاقة عملة عصرية — الرصيد أعلاه ومبدّلات العد لكل فئة.
class _CurrencyDenomCard extends StatelessWidget {
  final Currency currency;
  final double balance;
  final Map<double, TextEditingController> ctrls;
  final String Function(double) fmt;

  const _CurrencyDenomCard({
    required this.currency,
    required this.balance,
    required this.ctrls,
    required this.fmt,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppUi.surface(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppUi.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppColors.brandGreen, AppColors.brandGreenDark],
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                  ),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Text(
                  currency.code,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 12.5,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      CurrencyDenoms.displayName(currency),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'رصيد الصندوق: ${fmt(balance)} ${currency.code}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: balance >= 0
                            ? AppColors.success
                            : AppColors.error,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in ctrls.entries)
                _DenomStepper(denom: entry.key, ctrl: entry.value, fmt: fmt),
            ],
          ),
        ],
      ),
    );
  }
}

/// مبدّل أنيق لفئة واحدة: − [عدد] + مع اسم الفئة.
class _DenomStepper extends StatelessWidget {
  final double denom;
  final TextEditingController ctrl;
  final String Function(double) fmt;

  const _DenomStepper({
    required this.denom,
    required this.ctrl,
    required this.fmt,
  });

  void _bump(int delta) {
    final n = int.tryParse(ctrl.text.trim()) ?? 0;
    final next = n + delta;
    if (next >= 0) ctrl.text = '$next';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: AppUi.sunken(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppUi.border(context)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 56,
            child: Text(
              fmt(denom),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 12,
              ),
            ),
          ),
          _circleBtn(
            icon: Icons.remove_rounded,
            color: AppColors.error,
            onTap: () => _bump(-1),
          ),
          SizedBox(
            width: 46,
            height: 32,
            child: TextField(
              controller: ctrl,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '0',
                contentPadding: EdgeInsets.symmetric(vertical: 6),
                border: InputBorder.none,
              ),
            ),
          ),
          _circleBtn(
            icon: Icons.add_rounded,
            color: AppColors.success,
            onTap: () => _bump(1),
          ),
        ],
      ),
    );
  }

  Widget _circleBtn({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }
}
