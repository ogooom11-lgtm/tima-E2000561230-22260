import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:raseen_one/core/storage/app_database.dart';

void main() {
  test('local snapshot preserves financial records independently', () async {
    final dir = await Directory.systemTemp.createTemp('finaxis_backup_test_');
    final source = AppDatabase.forTesting(NativeDatabase.memory());
    AppDatabase? restored;
    try {
      final employee = await source.insertUser(UsersCompanion.insert(
        username: 'employee', password: 'test-only', branch: 'office',
      ));
      final currency = await source.insertCurrency(CurrenciesCompanion.insert(code: 'USD'));
      await source.insertTransaction(TransactionsCompanion.insert(
        userId: employee, currencyId: currency, type: 'استلام', amount: 125.50,
      ));
      final file = File(p.join(dir.path, 'snapshot.sqlite'));
      await source.customStatement('VACUUM INTO ?', [file.path]);
      expect(await file.exists(), isTrue);
      restored = AppDatabase.forTesting(NativeDatabase(file));
      final check = await restored.customSelect('PRAGMA integrity_check').getSingle();
      expect(check.data.values.single, 'ok');
      expect((await restored.getAllTransactions()).single.amount, 125.50);
      await source.insertTransaction(TransactionsCompanion.insert(
        userId: employee, currencyId: currency, type: 'استلام', amount: 50,
      ));
      expect(await source.getAllTransactions(), hasLength(2));
      expect(await restored.getAllTransactions(), hasLength(1));
    } finally {
      await restored?.close();
      await source.close();
      await dir.delete(recursive: true);
    }
  });
}
