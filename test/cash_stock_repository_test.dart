import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raseen_one/core/storage/app_database.dart';
import 'package:raseen_one/core/storage/cash_stock_repository.dart';

void main() {
  late AppDatabase db;
  late CashStockRepository stock;
  late int currency;
  late int employee;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (sqlite) {
      sqlite.execute('PRAGMA foreign_keys = ON');
    }));
    stock = CashStockRepository(db);
    currency = await db.insertCurrency(CurrenciesCompanion.insert(code: 'USD'));
    employee = await db.insertUser(UsersCompanion.insert(
      username: 'employee', password: 'test-only', branch: 'office',
    ));
    await stock.apply(currency, {10000: 5, 5000: 2});
  });

  tearDown(() async => db.close());

  test('stock increments and decrements exactly', () async {
    await stock.apply(currency, {10000: -2, 5000: 1});
    expect(await stock.load(currency), {10000: 3, 5000: 3});
  });

  test('insufficient stock rolls back every denomination', () async {
    await expectLater(stock.apply(currency, {10000: -1, 5000: -3}), throwsStateError);
    expect(await stock.load(currency), {10000: 5, 5000: 2});
  });

  test('movement and stock commit together', () async {
    await db.transaction(() async {
      await db.insertTransaction(TransactionsCompanion.insert(
        userId: employee, currencyId: currency, type: 'تسليم', amount: 100,
      ));
      await stock.apply(currency, {10000: -1});
    });
    expect(await db.getAllTransactions(), hasLength(1));
    expect((await stock.load(currency))[10000], 4);
  });

  test('movement failure rolls back stock', () async {
    await expectLater(db.transaction(() async {
      await stock.apply(currency, {10000: -1});
      await db.insertTransaction(TransactionsCompanion.insert(
        userId: employee, currencyId: currency, type: 'تسليم', amount: -100,
      ));
    }), throwsArgumentError);
    expect(await db.getAllTransactions(), isEmpty);
    expect((await stock.load(currency))[10000], 5);
  });
}
