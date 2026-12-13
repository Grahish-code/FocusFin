import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:path/path.dart' as p;

class DatabaseService {
  static Database? _database;

  // ─── Key derivation ────────────────────────────────────────────────────────

  String deriveKey(String masterPassword) {
    print('🔑 [DatabaseService] Deriving encryption key from master password...');
    final salt = 'focusfin_salt_v1';
    final combined = '$masterPassword$salt';
    final bytes = utf8.encode(combined);
    final digest = sha256.convert(bytes);
    print('🔑 [DatabaseService] Key derived successfully.');
    return digest.toString();
  }

  // ─── Open database ─────────────────────────────────────────────────────────

  Future<Database> openEncryptedDatabase(String encryptionKey) async {
    if (_database != null && _database!.isOpen) {
      print('🗄️ [DatabaseService] Database already open, reusing instance.');
      return _database!;
    }

    print('🗄️ [DatabaseService] Opening encrypted SQLCipher database...');
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'focusfin.db');
    print('🗄️ [DatabaseService] DB path: $path');

    _database = await openDatabase(
      path,
      password: encryptionKey,
      version: 4, // v4: bank_accounts table + transactions.account_id
      onCreate: _createTables,
      onUpgrade: _onUpgrade,
    );

    print('🗄️ [DatabaseService] ✅ Database opened successfully.');
    return _database!;
  }

  // ─── Table creation (Fresh Installs) ───────────────────────────────────────

  Future<void> _createTables(Database db, int version) async {
    print('🗄️ [DatabaseService] Creating tables (fresh install)...');

    await db.execute('''
      CREATE TABLE transactions (
        id          TEXT PRIMARY KEY,
        amount      REAL NOT NULL,
        type        TEXT NOT NULL,
        category    TEXT,
        date        TEXT NOT NULL,
        note        TEXT,
        source      TEXT,
        balance     REAL,
        raw_sms     TEXT,
        created_at  TEXT NOT NULL,
        account_id  TEXT
      )
    ''');
    print('🗄️ [DatabaseService] ✅ transactions table created.');

    // 👈 NEW: Budgets table for fresh installs
    await db.execute('''
      CREATE TABLE budgets (
        id TEXT PRIMARY KEY,
        category TEXT NOT NULL,
        amount REAL NOT NULL,
        month INTEGER NOT NULL,
        year INTEGER NOT NULL,
        UNIQUE(category, month, year)
      )
    ''');
    print('🗄️ [DatabaseService] ✅ budgets table created.');

    await _createBankAccountsTable(db);
  }

  static const _bankAccountsDdl = '''
    CREATE TABLE IF NOT EXISTS bank_accounts (
      id                TEXT PRIMARY KEY,
      bank_name         TEXT NOT NULL,
      last4             TEXT NOT NULL,
      card_last4        TEXT,
      nickname          TEXT,
      manual_balance    REAL,
      manual_balance_at TEXT,
      is_confirmed      INTEGER NOT NULL DEFAULT 1,
      created_at        TEXT NOT NULL,
      UNIQUE(bank_name, last4)
    )
  ''';

  Future<void> _createBankAccountsTable(Database db) async {
    await db.execute(_bankAccountsDdl);
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_transactions_account ON transactions(account_id, date)');
    print('🗄️ [DatabaseService] ✅ bank_accounts table created.');
  }

  // ─── Migration for existing installs ───────────────────────────────────────

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    print('🗄️ [DatabaseService] Upgrading DB from v$oldVersion → v$newVersion...');

    if (oldVersion < 2) {
      // Add the two new columns to existing v1 installs
      try {
        await db.execute('ALTER TABLE transactions ADD COLUMN balance REAL');
        print('🗄️ [DatabaseService] ✅ Added column: balance');
      } catch (e) {
        print('🗄️ [DatabaseService] ⚠️ balance column may already exist: $e');
      }
      try {
        await db.execute('ALTER TABLE transactions ADD COLUMN raw_sms TEXT');
        print('🗄️ [DatabaseService] ✅ Added column: raw_sms');
      } catch (e) {
        print('🗄️ [DatabaseService] ⚠️ raw_sms column may already exist: $e');
      }
    }

    // 👈 NEW: Safely add the budgets table for users upgrading from v1 or v2 to v3
    if (oldVersion < 3) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS budgets (
            id TEXT PRIMARY KEY,
            category TEXT NOT NULL,
            amount REAL NOT NULL,
            month INTEGER NOT NULL,
            year INTEGER NOT NULL,
            UNIQUE(category, month, year)
          )
        ''');
        print('🗄️ [DatabaseService] ✅ Added table: budgets');
      } catch (e) {
        print('🗄️ [DatabaseService] ⚠️ budgets table creation error: $e');
      }
    }

    // v4: per-account tracking. Existing rows keep account_id = NULL and are
    // linked later when the user saves that account's number.
    if (oldVersion < 4) {
      try {
        await db.execute('ALTER TABLE transactions ADD COLUMN account_id TEXT');
        print('🗄️ [DatabaseService] ✅ Added column: account_id');
      } catch (e) {
        print('🗄️ [DatabaseService] ⚠️ account_id column may already exist: $e');
      }
      try {
        await _createBankAccountsTable(db);
      } catch (e) {
        print('🗄️ [DatabaseService] ⚠️ bank_accounts table creation error: $e');
      }
    }
  }

  // ─── Insert transaction ────────────────────────────────────────────────────

  Future<bool> insertTransaction({
    required String id,
    required double amount,
    required String type,
    required String date,
    required String createdAt,
    double? balance,
    String? rawSms,
    String? source,
    String? note,
    String? category,
    String? accountId,
  }) async {
    if (_database == null || !_database!.isOpen) {
      print('🗄️ [DatabaseService] ❌ insertTransaction failed — DB not open.');
      return false;
    }

    print('🗄️ [DatabaseService] Inserting transaction → type=$type, amount=$amount, balance=$balance, source=$source');

    try {
      await _database!.insert(
        'transactions',
        {
          'id':         id,
          'amount':     amount,
          'type':       type,
          'category':   category,
          'date':       date,
          'note':       note,
          'source':     source,
          'balance':    balance,
          'raw_sms':    rawSms,
          'created_at': createdAt,
          'account_id': accountId,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      print('🗄️ [DatabaseService] ✅ Transaction inserted. id=$id');
      return true;
    } catch (e, stack) {
      print('🗄️ [DatabaseService] ❌ Insert failed: $e');
      print('🗄️ [DatabaseService] StackTrace: $stack');
      return false;
    }
  }

  // ─── Fetching transactions ─────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> fetchAllTransactions() async {
    if (_database == null || !_database!.isOpen) {
      print('🗄️ [DatabaseService] ❌ fetchAllTransactions — DB not open.');
      return [];
    }
    print('🗄️ [DatabaseService] Fetching all transactions...');
    final results = await _database!.query(
      'transactions',
      orderBy: 'date DESC',
    );
    print('🗄️ [DatabaseService] ✅ Fetched ${results.length} transactions.');
    return results;
  }

  // ─── Fetch Latest Balance ──────────────────────────────────────────────────

  Future<Map<String, dynamic>?> fetchLatestBalanceTransaction() async {
    if (_database == null || !_database!.isOpen) {
      print('🗄️ [DatabaseService] ❌ fetchLatestBalance — DB not open.');
      return null;
    }
    print('🗄️ [DatabaseService] Fetching latest transaction with a balance...');
    final results = await _database!.query(
      'transactions',
      where: 'balance IS NOT NULL',
      orderBy: 'date DESC',
      limit: 1,
    );

    if (results.isNotEmpty) {
      print('🗄️ [DatabaseService] ✅ Found latest balance in DB.');
      return results.first;
    }

    print('🗄️ [DatabaseService] ⚠️ No transactions with a balance found.');
    return null;
  }

  Future<List<Map<String, dynamic>>> fetchTransactionsForRange({
    required DateTime from,
    required DateTime to,
  }) async {
    if (_database == null || !_database!.isOpen) return [];
    final results = await _database!.query(
      'transactions',
      where: 'date >= ? AND date <= ?',
      whereArgs: [from.toIso8601String(), to.toIso8601String()],
      orderBy: 'date ASC',
    );
    return results;
  }

  Future<List<Map<String, dynamic>>> fetchUncategorizedTransactions() async {
    if (_database == null || !_database!.isOpen) return [];
    print('🗄️ [DatabaseService] Fetching uncategorized transactions...');
    final results = await _database!.query(
      'transactions',
      where: 'category IS NULL',
      orderBy: 'date DESC',
    );
    print('🗄️ [DatabaseService] ✅ Found ${results.length} uncategorized transactions.');
    return results;
  }

  // ─── update category ───────────────────────────────────────────────────────

  Future<bool> updateTransactionCategory({
    required String id,
    required String category,
  }) async {
    if (_database == null || !_database!.isOpen) return false;
    try {
      await _database!.update(
        'transactions',
        {'category': category},
        where: 'id = ?',
        whereArgs: [id],
      );
      print('🗄️ [DatabaseService] ✅ Category updated → id=$id category=$category');
      return true;
    } catch (e) {
      print('🗄️ [DatabaseService] ❌ Category update failed: $e');
      return false;
    }
  }

  // ─── BUDGET METHODS (NEW) ──────────────────────────────────────────────────

  Future<bool> insertOrUpdateBudget({
    required String id,
    required String category,
    required double amount,
    required int month,
    required int year,
  }) async {
    if (_database == null || !_database!.isOpen) return false;

    try {
      await _database!.insert(
        'budgets',
        {
          'id': id,
          'category': category,
          'amount': amount,
          'month': month,
          'year': year,
        },
        conflictAlgorithm: ConflictAlgorithm.replace, // Overwrites if user updates limit
      );
      print('🗄️ [DatabaseService] ✅ Budget saved for $category ($month/$year)');
      return true;
    } catch (e) {
      print('🗄️ [DatabaseService] ❌ Budget insert failed: $e');
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> fetchBudgetsForMonth(int month, int year) async {
    if (_database == null || !_database!.isOpen) return [];

    final results = await _database!.query(
      'budgets',
      where: 'month = ? AND year = ?',
      whereArgs: [month, year],
    );
    return results;
  }

  // ─── DELETE TRANSACTION ──────────────────────────────────────────────────

  Future<bool> deleteTransaction(String id) async {
    if (_database == null || !_database!.isOpen) return false;
    try {
      await _database!.delete(
        'transactions',
        where: 'id = ?',
        whereArgs: [id],
      );
      print('🗄️ [DatabaseService] ✅ Transaction deleted: $id');
      return true;
    } catch (e) {
      print('🗄️ [DatabaseService] ❌ Delete failed: $e');
      return false;
    }
  }

  // ─── EDIT TRANSACTION ────────────────────────────────────────────────────

  Future<bool> updateTransactionDetails({
    required String id,
    required double amount,
    required String type,
    required String category,
    String? note,
  }) async {
    if (_database == null || !_database!.isOpen) return false;
    try {
      // Note: We leave the 'date' and 'raw_sms' alone, just updating the user-editable fields.
      await _database!.update(
        'transactions',
        {
          'amount': amount,
          'type': type,
          'category': category,
          'note': note,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      print('🗄️ [DatabaseService] ✅ Transaction updated: $id');
      return true;
    } catch (e) {
      print('🗄️ [DatabaseService] ❌ Update failed: $e');
      return false;
    }
  }

  // ─── BANK ACCOUNTS ─────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> fetchBankAccounts() async {
    if (!isOpen) return [];
    return _database!.query('bank_accounts', orderBy: 'bank_name ASC, created_at ASC');
  }

  /// Inserts or replaces a bank account row.
  Future<bool> upsertBankAccount(Map<String, dynamic> row) async {
    if (!isOpen) return false;
    try {
      await _database!.insert('bank_accounts', row,
          conflictAlgorithm: ConflictAlgorithm.replace);
      return true;
    } catch (e) {
      print('🗄️ [DatabaseService] ❌ upsertBankAccount failed: $e');
      return false;
    }
  }

  Future<bool> updateBankAccount(String id, Map<String, dynamic> values) async {
    if (!isOpen) return false;
    try {
      await _database!.update('bank_accounts', values, where: 'id = ?', whereArgs: [id]);
      return true;
    } catch (e) {
      print('🗄️ [DatabaseService] ❌ updateBankAccount failed: $e');
      return false;
    }
  }

  /// Removes the account. Its transactions stay but are unlinked.
  Future<bool> deleteBankAccount(String id) async {
    if (!isOpen) return false;
    try {
      await _database!.transaction((txn) async {
        await txn.update('transactions', {'account_id': null},
            where: 'account_id = ?', whereArgs: [id]);
        await txn.delete('bank_accounts', where: 'id = ?', whereArgs: [id]);
      });
      return true;
    } catch (e) {
      print('🗄️ [DatabaseService] ❌ deleteBankAccount failed: $e');
      return false;
    }
  }

  /// Latest SMS transaction for this account that carried an "Avl Bal".
  Future<Map<String, dynamic>?> fetchLatestBalanceForAccount(String accountId) async {
    if (!isOpen) return null;
    final rows = await _database!.query(
      'transactions',
      where: 'account_id = ? AND balance IS NOT NULL',
      whereArgs: [accountId],
      orderBy: 'date DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Credits minus debits for this account strictly after [afterIso].
  Future<double> netChangeForAccountSince(String accountId, String afterIso) async {
    if (!isOpen) return 0;
    final rows = await _database!.rawQuery('''
      SELECT COALESCE(SUM(CASE WHEN type = 'credit' THEN amount ELSE -amount END), 0) AS net
      FROM transactions
      WHERE account_id = ? AND date > ?
    ''', [accountId, afterIso]);
    return (rows.first['net'] as num?)?.toDouble() ?? 0;
  }

  /// SMS transactions of a bank that are not linked to any account yet.
  Future<List<Map<String, dynamic>>> fetchUnlinkedSmsTransactions(String bankName) async {
    if (!isOpen) return [];
    return _database!.query(
      'transactions',
      columns: ['id', 'raw_sms'],
      where: 'account_id IS NULL AND source = ? AND raw_sms IS NOT NULL',
      whereArgs: [bankName],
    );
  }

  Future<void> linkTransactionsToAccount(List<String> txIds, String accountId) async {
    if (!isOpen || txIds.isEmpty) return;
    final batch = _database!.batch();
    for (final id in txIds) {
      batch.update('transactions', {'account_id': accountId},
          where: 'id = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
  }

  // ─── Close ─────────────────────────────────────────────────────────────────

  Future<void> closeDatabase() async {
    print('🗄️ [DatabaseService] Closing database...');
    await _database?.close();
    _database = null;
    print('🗄️ [DatabaseService] ✅ Database closed.');
  }

  bool get isOpen => _database != null && _database!.isOpen;
}