import '../storage/app_database.dart';
import '../storage/device_settings.dart';
import 'cashbox_balance.dart';
import 'currency_denoms.dart';

/// تنبيه صندوق واحد موحّد (سالب / منخفض / مخاطر المعلّقات / فئة نافدة).
class CashAlert {
  /// مفتاح فريد يمنع تكرار التنبيه نفسه.
  final String key;
  final bool severe;
  final String title;
  final String message;
  final int currencyId;

  const CashAlert({
    required this.key,
    required this.severe,
    required this.title,
    required this.message,
    required this.currencyId,
  });
}

/// التقييم الموحّد لتنبيهات الصندوق — مصدر واحد تستخدمه كل الشاشات.
///
/// المعايير:
/// 1. رصيد سالب (تنبيه حرج).
/// 2. رصيد أقل من الحد الأدنى المحفوظ للعملة (تنبيه منخفض).
/// 3. مخزون المعلّقات سينهي العملة بالسالب (تحذير استباقي).
/// 4. فئة ورقية نافدة — فقط عند تفعيل نظام الفئات.
class CashAlerts {
  CashAlerts._();

  static String _fmt(double d) =>
      d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(2);

  /// يقيّم الأرصدة ويعيد التنبيهات النشطة فقط (يقرأ الإعدادات ومخزون
  /// الفئات بنفسه).
  static Future<List<CashAlert>> evaluate(
    AppDatabase db,
    Map<int, CurrencyCashSummary> balances,
  ) async {
    final minBals = await DeviceSettings.allMinBalances();
    final denomsOn = await DeviceSettings.denomsEnabled();
    final watchEmpty = denomsOn && await DeviceSettings.alertOnEmptyDenom();

    final empties = <int, Set<double>>{};
    if (watchEmpty) {
      for (final s in balances.values) {
        final stock = await CurrencyDenoms.loadStock(s.currency);
        final empty = <double>{};
        stock.forEach((denom, count) {
          if (count <= 0) empty.add(denom);
        });
        if (empty.isNotEmpty) empties[s.currency.id] = empty;
      }
    }

    return evaluateWith(
      balances,
      minBals: minBals,
      emptyDenoms: empties,
    );
  }

  /// النسخة النقية (بلا قراءة إعدادات) — تُستخدم من اللوحة مباشرة.
  static List<CashAlert> evaluateWith(
    Map<int, CurrencyCashSummary> balances, {
    required Map<int, double> minBals,
    Map<int, Set<double>> emptyDenoms = const {},
  }) {
    final alerts = <CashAlert>[];
    for (final s in balances.values) {
      final id = s.currency.id;
      final code = s.currency.code;

      if (s.currentTotal < 0) {
        alerts.add(
          CashAlert(
            key: 'neg-$id',
            severe: true,
            title: 'رصيد سالب — $code',
            message: 'رصيد الصندوق أصبح بالسالب: ${_fmt(s.currentTotal)}',
            currencyId: id,
          ),
        );
      }

      final min = minBals[id] ?? 0;
      if (min > 0 && s.currentTotal < min) {
        alerts.add(
          CashAlert(
            key: 'low-$id',
            title: 'رصيد منخفض — $code',
            message: 'الرصيد ${_fmt(s.currentTotal)} نزل تحت الحد ${_fmt(min)}',
            currencyId: id,
          ),
        );
      }

      if (s.currentTotal >= 0 && s.afterDeliveryTotal < 0) {
        alerts.add(
          CashAlert(
            key: 'risk-$id',
            title: 'تحذير المعلّقات — $code',
            message:
                'تنفيذ كل المعلّقات سيرفع الرصيد إلى ${_fmt(s.afterDeliveryTotal)}',
            currencyId: id,
          ),
        );
      }

      for (final denom in emptyDenoms[id] ?? const <double>{}) {
        alerts.add(
          CashAlert(
            key: 'denom-$id-$denom',
            title: 'فئة نافدة — $code',
            message: 'الفئة ${_fmt(denom)} نفدت من الصندوق',
            currencyId: id,
          ),
        );
      }
    }
    return alerts;
  }
}
