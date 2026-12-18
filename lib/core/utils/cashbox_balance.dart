import '../storage/app_database.dart';
import 'currency_denoms.dart';
import 'fixed_decimal.dart';

// Compatibility boundary: legacy REAL values are quantized to minor units.
BigInt _minorUnits(double value) {
  if (!value.isFinite || value.abs() >= 1e15) {
    throw StateError('Invalid legacy monetary value');
  }
  return FixedDecimal.parse(value.toStringAsFixed(2), scale: 2).units;
}
double _displayAmount(BigInt units) => double.parse(FixedDecimal(units, 2).toString());

/// ملخص رصيد عملة واحدة في الصندوق.
class CurrencyCashSummary {
  final Currency currency;
  BigInt _current = BigInt.zero;
  BigInt _after = BigInt.zero;
  final Map<String, BigInt> _currentTypes = {};
  final Map<String, BigInt> _afterTypes = {};
  double get currentTotal => _displayAmount(_current);
  double get afterDeliveryTotal => _displayAmount(_after);
  Map<String, double> get byTypeCurrent => _currentTypes.map((k,v) => MapEntry(k,_displayAmount(v)));
  Map<String, double> get byTypeAfter => _afterTypes.map((k,v) => MapEntry(k,_displayAmount(v)));

  CurrencyCashSummary({required this.currency});

  String get displayName => CurrencyDenoms.displayName(currency);

  double pendingDeliveryImpact(int currencyId) {
    // الفرق بين بعد التسليم والحالي = أثر المعلقة على هذه العملة
    return _displayAmount(_after - _current);
  }
}

class CashboxBalanceCalculator {
  CashboxBalanceCalculator._();

  static Future<Map<int, CurrencyCashSummary>> calculate(
    AppDatabase db, {
    String boxType = 'كامل', // كامل | حركات | صرف
  }) async {
    final currencies = await db.getAllCurrencies();
    final transactions = await db.getAllTransactions();

    final summaries = <int, CurrencyCashSummary>{
      for (final c in currencies) c.id: CurrencyCashSummary(currency: c),
    };

    void apply({
      required bool afterDeliveryMode,
      required int? currencyId,
      required double value,
      required String source,
    }) {
      if (currencyId == null) return;
      final s = summaries[currencyId];
      if (s == null) return;
      final units = _minorUnits(value);
      if (afterDeliveryMode) {
        s._after += units;
        s._afterTypes[source] = (s._afterTypes[source] ?? BigInt.zero) + units;
      } else {
        s._current += units;
        s._currentTypes[source] = (s._currentTypes[source] ?? BigInt.zero) + units;
      }
    }

    void processTx(Transaction transaction, {required bool afterDeliveryMode}) {
      if (transaction.movementState == 'ملغية' ||
          transaction.status == 'الغاء' ||
          transaction.status == 'ملغية') {
        return;
      }

      final type = transaction.type;
      final isExchange = type == 'حركة تسوية' || type.contains('صرف');

      if (boxType == 'حركات' && isExchange) return;
      if (boxType == 'صرف' && !isExchange) return;

      // 1. حركة تسليم
      if (type == 'حركة تسليم' || type.contains('تسليم')) {
        final include = transaction.status == 'تم التسليم' || afterDeliveryMode;
        if (include) {
          apply(
            afterDeliveryMode: afterDeliveryMode,
            currencyId: transaction.currencyId,
            value: -transaction.amount,
            source: 'تسليم (-)',
          );
          if (transaction.targetCurrencyId != null &&
              transaction.targetAmount != null) {
            apply(
              afterDeliveryMode: afterDeliveryMode,
              currencyId: transaction.targetCurrencyId,
              value: -transaction.targetAmount!,
              source: 'تسليم فرعي (-)',
            );
          }
        }
      }
      // 2. حركة استلام
      else if (type == 'حركة استلام' || type.contains('استلام')) {
        apply(
          afterDeliveryMode: afterDeliveryMode,
          currencyId: transaction.currencyId,
          value: transaction.amount,
          source: 'استلام (+)',
        );
        if (transaction.targetCurrencyId != null &&
            transaction.targetAmount != null) {
          apply(
            afterDeliveryMode: afterDeliveryMode,
            currencyId: transaction.targetCurrencyId,
            value: transaction.targetAmount!,
            source: 'استلام فرعي (+)',
          );
        }
      }
      // 3. حركة مرسلة — المستلم والأجور فقط يدخلان الصندوق.
      //    المبلغ المرسل لا يؤثّر على الأرصدة (يُسوَّى بين المكاتب).
      else if (type == 'حركة مرسلة' || type.contains('مرسلة')) {
        apply(
          afterDeliveryMode: afterDeliveryMode,
          currencyId: transaction.currencyId,
          value: transaction.amount,
          source: 'مرسلة مستلم (+)',
        );
        if (transaction.feesCurrencyId != null && transaction.fees != null) {
          apply(
            afterDeliveryMode: afterDeliveryMode,
            currencyId: transaction.feesCurrencyId,
            value: transaction.fees!,
            source: 'أجور الحوالة (+)',
          );
        }
      }
      // 4. حركة تسوية (صرف)
      else if (type == 'حركة تسوية' || type.contains('صرف')) {
        apply(
          afterDeliveryMode: afterDeliveryMode,
          currencyId: transaction.currencyId,
          value: -transaction.amount,
          source: 'تسوية مخرج (-)',
        );
        if (transaction.targetCurrencyId != null &&
            transaction.targetAmount != null) {
          apply(
            afterDeliveryMode: afterDeliveryMode,
            currencyId: transaction.targetCurrencyId,
            value: transaction.targetAmount!,
            source: 'تسوية مدخل (+)',
          );
        }
      }
      // 5. حركة يوزر
      else if (type == 'حركة يوزر' || type.contains('يوزر')) {
        apply(
          afterDeliveryMode: afterDeliveryMode,
          currencyId: transaction.currencyId,
          value: -transaction.amount,
          source: 'حركة يوزر (-)',
        );
        if (transaction.targetCurrencyId != null &&
            transaction.targetAmount != null) {
          apply(
            afterDeliveryMode: afterDeliveryMode,
            currencyId: transaction.targetCurrencyId,
            value: -transaction.targetAmount!,
            source: 'يوزر فرعي (-)',
          );
        }
      }
    }

    for (final tx in transactions) {
      processTx(tx, afterDeliveryMode: false);
      processTx(tx, afterDeliveryMode: true);
    }

    return summaries;
  }

  static Future<List<Transaction>> pendingDeliveriesForCurrency(
    AppDatabase db,
    int currencyId,
  ) async {
    final all = await db.getAllTransactions();
    return all.where((t) {
      final isDelivery = t.type == 'حركة تسليم' || t.type.contains('تسليم');
      final pending = t.status == 'مضافة' && t.movementState == 'مفعلة';
      if (!isDelivery || !pending) return false;
      return t.currencyId == currencyId || t.targetCurrencyId == currencyId;
    }).toList();
  }

  /// إحصائيات يومية + معلقة لعملة واحدة.
  static Future<CurrencyDayStats> dayStatsForCurrency(
    AppDatabase db,
    int currencyId, {
    DateTime? day,
  }) async {
    final all = await db.getAllTransactions();
    final target = day ?? DateTime.now();
    final stats = CurrencyDayStats();

    double amountOnCurrency(Transaction t) {
      if (t.currencyId == currencyId) return t.amount;
      if (t.targetCurrencyId == currencyId) return t.targetAmount ?? 0;
      if (t.feesCurrencyId == currencyId) return t.fees ?? 0;
      return 0;
    }

    bool touchesCurrency(Transaction t) {
      return t.currencyId == currencyId ||
          t.targetCurrencyId == currencyId ||
          t.feesCurrencyId == currencyId;
    }

    bool isSameDay(DateTime d) {
      final local = d.toLocal();
      return local.year == target.year &&
          local.month == target.month &&
          local.day == target.day;
    }

    bool isCancelled(Transaction t) {
      return t.movementState == 'ملغية' ||
          t.status == 'الغاء' ||
          t.status == 'ملغية';
    }

    bool isDeliveryType(String type) =>
        type == 'حركة تسليم' ||
        (type.contains('تسليم') && !type.contains('يوزر'));

    bool isUserType(String type) =>
        type == 'حركة يوزر' || type.contains('يوزر');

    bool isReceiveType(String type) =>
        type == 'حركة استلام' || type.contains('استلام');

    bool isSentType(String type) =>
        type == 'حركة مرسلة' || type.contains('مرسلة');

    bool isExchangeType(String type) =>
        type == 'حركة تسوية' || type.contains('صرف') || type.contains('تسوية');

    for (final t in all) {
      if (!touchesCurrency(t)) continue;
      final amount = _minorUnits(amountOnCurrency(t)).abs();
      final type = t.type;

      // المعلقة (كل الأوقات) — تسليم مضاف ومفعّل
      if (isDeliveryType(type) &&
          t.status == 'مضافة' &&
          t.movementState == 'مفعلة') {
        stats.pendingCount += 1;
        stats._pendingUnits += amount;
      }

      // إحصائيات اليوم فقط
      if (!isSameDay(t.createdAt)) continue;

      stats.addedTodayCount += 1;
      stats._addedTodayUnits += amount;

      if (isCancelled(t)) {
        stats.cancelledCount += 1;
        stats._cancelledUnits += amount;
        continue;
      }

      if (isDeliveryType(type)) {
        stats.deliveryCount += 1;
        stats._deliveryUnits += amount;
        if (t.status == 'تم التسليم') {
          stats.deliveredDoneCount += 1;
          stats._deliveredDoneUnits += amount;
        }
      } else if (isUserType(type)) {
        // حركة يوزر = تسليم مكتمل فوراً
        stats.deliveryCount += 1;
        stats._deliveryUnits += amount;
        stats.deliveredDoneCount += 1;
        stats._deliveredDoneUnits += amount;
      } else if (isReceiveType(type)) {
        stats.receiveCount += 1;
        stats._receiveUnits += amount;
      } else if (isSentType(type)) {
        stats.sentCount += 1;
        stats._sentUnits += amount;
      } else if (isExchangeType(type)) {
        stats.exchangeCount += 1;
        stats._exchangeUnits += amount;
      }
    }

    return stats;
  }
}

/// إحصائيات يوم واحد + المعلقة لعملة.
class CurrencyDayStats {
  int addedTodayCount = 0;
  BigInt _addedTodayUnits = BigInt.zero;
  double get addedTodayAmount => _displayAmount(_addedTodayUnits);

  int deliveryCount = 0;
  BigInt _deliveryUnits = BigInt.zero;
  double get deliveryAmount => _displayAmount(_deliveryUnits);

  int receiveCount = 0;
  BigInt _receiveUnits = BigInt.zero;
  double get receiveAmount => _displayAmount(_receiveUnits);

  int sentCount = 0;
  BigInt _sentUnits = BigInt.zero;
  double get sentAmount => _displayAmount(_sentUnits);

  int exchangeCount = 0;
  BigInt _exchangeUnits = BigInt.zero;
  double get exchangeAmount => _displayAmount(_exchangeUnits);

  int deliveredDoneCount = 0;
  BigInt _deliveredDoneUnits = BigInt.zero;
  double get deliveredDoneAmount => _displayAmount(_deliveredDoneUnits);

  int cancelledCount = 0;
  BigInt _cancelledUnits = BigInt.zero;
  double get cancelledAmount => _displayAmount(_cancelledUnits);

  int pendingCount = 0;
  BigInt _pendingUnits = BigInt.zero;
  double get pendingAmount => _displayAmount(_pendingUnits);
}
