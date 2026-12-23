import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/password_hash.dart';
import 'database_key.dart';
import 'sqlcipher_windows.dart';

part 'app_database.g.dart';

/// جدول المستخدمين
class Users extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get username => text().withLength(min: 3, max: 32)();
  TextColumn get password => text()();
  TextColumn get role =>
      text().withDefault(const Constant("user"))(); // admin/user
  TextColumn get branch => text().withLength(min: 2, max: 50)(); // الفرع
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// جدول العملات
class Currencies extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get code => text().withLength(min: 2, max: 10)(); // USD, SYP...
  TextColumn get name => text().nullable()();
  RealColumn get rate => real().withDefault(const Constant(1.0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// جدول الحركات
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get userId => integer().customConstraint('REFERENCES users(id)')();
  IntColumn get currencyId =>
      integer().customConstraint('REFERENCES currencies(id)')();
  IntColumn get targetCurrencyId =>
      integer().nullable().customConstraint('NULL REFERENCES currencies(id)')();
  IntColumn get feesCurrencyId =>
      integer().nullable().customConstraint('NULL REFERENCES currencies(id)')();

  TextColumn get createdByName =>
      text().withDefault(const Constant("غير معروف"))();
  TextColumn get type => text()(); // إضافة حركة تسليم / استلام / مرسلة / صرف
  TextColumn get beneficiary => text().nullable()();
  RealColumn get amount => real()();
  RealColumn get targetAmount => real().nullable()();
  RealColumn get exchangeRate => real().nullable()();
  RealColumn get fees => real().nullable()();
  TextColumn get operation => text().nullable()(); // قص / ضرب
  TextColumn get note => text().nullable()();

  TextColumn get movementState => text().withDefault(const Constant("مفعلة"))();
  TextColumn get status => text().withDefault(const Constant("قيد التسليم"))();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// جدول التعديلات
class Edits extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get transactionId =>
      integer().customConstraint('REFERENCES transactions(id)')();

  TextColumn get field => text()();
  TextColumn get oldValue => text()();
  TextColumn get newValue => text()();
  DateTimeColumn get editedAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get editedBy => text().withDefault(const Constant("system"))();
}

@DriftDatabase(tables: [Users, Currencies, Transactions, Edits])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());
  AppDatabase.forTesting(QueryExecutor executor) : super(executor);

  static Future<File> databaseFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File(p.join(dir.path, 'finaxis_encrypted.sqlite'));
  }

  @override
  int get schemaVersion => 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _installFinancialGuards();
    },
    onUpgrade: (m, from, to) async {
      if (from < 3) {
        // عمود branch مطلوب (NOT NULL) بلا قيمة افتراضية في مخطط الجدول؛
        // إضافته عبر m.addColumn تفشل على SQLite، لذا نستخدم عبارة مخصصة
        // بقيمة افتراضية حتى تنجح الترقية على قواعد بيانات قديمة.
        await customStatement(
          "ALTER TABLE users ADD COLUMN branch TEXT NOT NULL DEFAULT ''",
        );
      }
      if (from < 4) {
        await m.addColumn(transactions, transactions.status);
      }
      if (from < 5) {
        await m.addColumn(transactions, transactions.targetCurrencyId);
        await m.addColumn(transactions, transactions.feesCurrencyId);
        await m.addColumn(transactions, transactions.createdByName);
        await m.addColumn(transactions, transactions.targetAmount);
        await m.addColumn(transactions, transactions.movementState);
      }
      if (from < 6) await _installFinancialGuards();
    },
  );

  Future<void> _installFinancialGuards() async {
    for (final event in ['INSERT', 'UPDATE']) {
      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS financial_guard_$event
        BEFORE $event ON transactions
        WHEN NEW.amount IS NULL OR NEW.amount <= 0 OR NEW.amount >= 1e15
          OR (NEW.target_amount IS NOT NULL AND (NEW.target_amount <= 0 OR NEW.target_amount >= 1e15))
          OR (NEW.exchange_rate IS NOT NULL AND (NEW.exchange_rate <= 0 OR NEW.exchange_rate >= 1e15))
          OR (NEW.fees IS NOT NULL AND (NEW.fees < 0 OR NEW.fees >= 1e15))
        BEGIN
          SELECT RAISE(ABORT, 'Invalid financial value');
        END
      ''');
    }
  }

  // ---------- Users ----------
  Future<int> insertUser(UsersCompanion entry) => into(users).insert(entry);
  Future<List<User>> getAllUsers() => select(users).get();
  Future<User?> getUserById(int id) =>
      (select(users)..where((u) => u.id.equals(id))).getSingleOrNull();
  Future<User?> getUserByUsername(String username) => (select(
    users,
  )..where((u) => u.username.equals(username))).getSingleOrNull();

  /// يتحقق من بيانات الدخول.
  ///
  /// كلمات المرور مخزّنة باستخدام PBKDF2 وملح عشوائي؛ لا يقبل النص الصريح.
  Future<User?> authenticateUser(String username, String password) async {
    final user = await getUserByUsername(username.trim());
    if (user == null) return null;
    final check = PasswordHash.check(password, user.password);
    if (!check.ok) return null;
    if (check.legacy) {
      // ترقية شفافة: نستبدل النص الصريح بالقيمة المجزّأة فوراً.
      await (update(users)..where((u) => u.id.equals(user.id))).write(
        UsersCompanion(password: Value(PasswordHash.encode(password))),
      );
    }
    return user;
  }

  // ---------- Currencies ----------
  Future<int> insertCurrency(CurrenciesCompanion entry) =>
      into(currencies).insert(entry);
  Future<List<Currency>> getAllCurrencies() => select(currencies).get();
  Future<int> updateCurrency(int id, CurrenciesCompanion entry) =>
      (update(currencies)..where((c) => c.id.equals(id))).write(entry);
  Future<int> deleteCurrency(int id) =>
      (delete(currencies)..where((c) => c.id.equals(id))).go();

  // ---------- Transactions ----------
  void _validateFinancialValues(TransactionsCompanion entry) {
    void validate(double? value, String field, {bool positive = false}) {
      if (value == null) return;
      if (!value.isFinite || value.abs() >= 1e15 ||
          (positive ? value <= 0 : value < 0)) {
        throw ArgumentError('Invalid financial value: $field');
      }
    }
    if (entry.amount.present) validate(entry.amount.value, 'amount', positive: true);
    if (entry.targetAmount.present) validate(entry.targetAmount.value, 'targetAmount', positive: true);
    if (entry.exchangeRate.present) validate(entry.exchangeRate.value, 'exchangeRate', positive: true);
    if (entry.fees.present) validate(entry.fees.value, 'fees');
  }

  Future<int> insertTransaction(TransactionsCompanion entry) {
    _validateFinancialValues(entry);
    return into(transactions).insert(entry);
  }
  Future<List<Transaction>> getAllTransactions() => (select(
    transactions,
  )..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();
  Future<int> updateTransaction(int id, TransactionsCompanion entry) {
    _validateFinancialValues(entry);
    return (update(transactions)..where((t) => t.id.equals(id))).write(entry);
  }
  Future<int> deleteTransaction(int id) =>
      (delete(transactions)..where((t) => t.id.equals(id))).go();

  // ---------- Edits ----------
  Future<int> insertEdit(EditsCompanion entry) => into(edits).insert(entry);
  Future<List<Edit>> getEditsForTransaction(int transactionId) => (select(
    edits,
  )..where((e) => e.transactionId.equals(transactionId))).get();

  // ---------- Dynamic Syrian Offices Management ----------
  Future<List<String>> getOfficeNames() async {
    try {
      final rows = await customSelect(
        'SELECT name FROM offices ORDER BY id ASC',
      ).get();
      return rows.map((row) => row.read<String>('name')).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> addOffice(String name) async {
    await customStatement('INSERT INTO offices (name) VALUES (?)', [name]);
  }

  Future<void> deleteOffice(String name) async {
    await customStatement('DELETE FROM offices WHERE name = ?', [name]);
  }

  Future<void> ensureInitialData() async {
    // نحتفظ بالجدول لتوافق قواعد البيانات القديمة فقط؛ لا توجد إدارة فروع.
    await customStatement(
      'CREATE TABLE IF NOT EXISTS offices (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)',
    );
    // لا توجد صلاحيات مسؤول؛ الحسابات كلها موظفون.
    await customStatement(
      "UPDATE users SET role = 'user' WHERE role <> 'user'",
    );
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    SqlCipherWindows.initialize();
    final file = await AppDatabase.databaseFile();
    final key = await DatabaseKey.loadOrCreate(encryptedDatabase: file);

    return NativeDatabase(file, logStatements: false, setup: (db) {
      SqlCipherWindows.configure(db, key);
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('PRAGMA busy_timeout = 5000');
      // Reduce residual deleted data and prevent disk-backed temporary tables.
      db.execute('PRAGMA secure_delete = ON');
      db.execute('PRAGMA temp_store = MEMORY');
    });
  });
}
