import 'package:drift/drift.dart';
import 'app_database.dart';

/// Denominations are represented in integer minor units, never REAL.
/// Call apply inside the same database transaction as the financial movement.
class CashStockRepository {
  final AppDatabase db;
  CashStockRepository(this.db);

  Future<void> initialize() => db.customStatement('''
    CREATE TABLE IF NOT EXISTS cash_stock (
      currency_id INTEGER NOT NULL REFERENCES currencies(id),
      denomination_minor INTEGER NOT NULL CHECK(typeof(denomination_minor) = 'integer' AND denomination_minor > 0),
      quantity INTEGER NOT NULL CHECK(typeof(quantity) = 'integer' AND quantity >= 0),
      PRIMARY KEY(currency_id, denomination_minor)
    )
  ''');

  Future<Map<int, int>> load(int currencyId) async {
    await initialize();
    final rows = await db.customSelect(
      'SELECT denomination_minor, quantity FROM cash_stock WHERE currency_id = ?',
      variables: [Variable<int>(currencyId)],
    ).get();
    return {for (final row in rows) row.read<int>('denomination_minor'): row.read<int>('quantity')};
  }

  Future<void> apply(int currencyId, Map<int, int> deltas) async {
    await db.transaction(() async {
      await initialize();
      for (final entry in deltas.entries) {
        if (entry.key <= 0) throw ArgumentError('Invalid denomination');
        final current = (await load(currencyId))[entry.key] ?? 0;
        final next = current + entry.value;
        if (next < 0) throw StateError('Insufficient denomination stock');
        await db.customStatement(
          'INSERT INTO cash_stock(currency_id, denomination_minor, quantity) VALUES (?, ?, ?) '
          'ON CONFLICT(currency_id, denomination_minor) DO UPDATE SET quantity = excluded.quantity',
          [currencyId, entry.key, next],
        );
      }
    });
  }
  /// Replace one currency's stock atomically after a manual count.
  Future<void> replace(int currencyId, Map<int, int> counts) async {
    if (counts.entries.any((entry) => entry.key <= 0 || entry.value < 0)) {
      throw ArgumentError('Invalid denomination or quantity');
    }
    await db.transaction(() async {
      await initialize();
      await db.customStatement('DELETE FROM cash_stock WHERE currency_id = ?', [currencyId]);
      await apply(currencyId, counts);
    });
  }

  /// Clear stock as part of an explicitly confirmed financial reset.
  Future<void> clearAll() async {
    await db.transaction(() async {
      await initialize();
      await db.customStatement('DELETE FROM cash_stock');
    });
  }
}
