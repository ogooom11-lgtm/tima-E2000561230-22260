import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raseen_one/core/storage/app_database.dart';

void main() {
  late AppDatabase db;
  late int userId;
  late int currencyId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (sqlite) {
      sqlite.execute('PRAGMA foreign_keys = ON');
    }));
    userId = await db.insertUser(UsersCompanion.insert(
      username: 'employee',
      password: 'test-only',
      branch: 'office',
    ));
    currencyId = await db.insertCurrency(CurrenciesCompanion.insert(code: 'USD'));
  });

  tearDown(() async => db.close());

  TransactionsCompanion movement(double amount, {int? currency}) =>
      TransactionsCompanion.insert(
        userId: userId,
        currencyId: currency ?? currencyId,
        type: 'حركة استلام',
        amount: amount,
      );

  test('valid movement is persisted', () async {
    await db.insertTransaction(movement(125.50));
    final rows = await db.getAllTransactions();
    expect(rows.single.amount, 125.50);
  });

  test('rejects negative, zero and non-finite amounts', () async {
    for (final amount in [-1.0, 0.0, double.nan, double.infinity]) {
      expect(() => db.insertTransaction(movement(amount)), throwsArgumentError);
    }
    expect(await db.getAllTransactions(), isEmpty);
  });

  test('foreign keys reject nonexistent currency', () async {
    await expectLater(db.insertTransaction(movement(10, currency: 999999)), throwsA(anything));
    expect(await db.getAllTransactions(), isEmpty);
  });

  test('SQL guard rejects invalid direct update', () async {
    final id = await db.insertTransaction(movement(100));
    await expectLater(
      db.customStatement('UPDATE transactions SET amount = -1 WHERE id = ?', [id]),
      throwsA(anything),
    );
    expect((await db.getAllTransactions()).single.amount, 100);
  });

  test('transaction rollback leaves no partial movement', () async {
    await expectLater(db.transaction(() async {
      await db.insertTransaction(movement(100));
      throw StateError('simulated failure');
    }), throwsStateError);
    expect(await db.getAllTransactions(), isEmpty);
  });

  test('referenced currency cannot be deleted', () async {
    await db.insertTransaction(movement(10));
    await expectLater(db.deleteCurrency(currencyId), throwsA(anything));
    expect(await db.getAllCurrencies(), hasLength(1));
  });
}
