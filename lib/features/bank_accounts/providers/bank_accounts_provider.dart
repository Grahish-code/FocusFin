import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/bank_sender_ids.dart';
import '../../database/providers/database_provider.dart';
import '../../database/services/database_service.dart';
import '../../setup/providers/setup_provider.dart';
import '../models/bank_account.dart';
import '../services/account_number_extractor.dart';

class BankAccountsState {
  final List<BankAccountView> accounts;
  final bool isLoading;

  const BankAccountsState({this.accounts = const [], this.isLoading = false});

  List<BankAccountView> forBank(String bankName) =>
      accounts.where((a) => a.account.bankName == bankName).toList();

  /// Sum of every account whose balance is known.
  double get totalKnownBalance =>
      accounts.fold(0, (sum, a) => sum + (a.balance ?? 0));

  int get knownCount => accounts.where((a) => a.balance != null).length;

  /// Most recent "as of" time among known balances.
  DateTime? get latestAsOf {
    DateTime? latest;
    for (final a in accounts) {
      final t = a.balanceAsOf;
      if (t != null && (latest == null || t.isAfter(latest))) latest = t;
    }
    return latest;
  }
}

/// Outcome of checking an incoming SMS against the saved accounts.
class AccountResolution {
  /// Account to link the transaction to; null means skip the SMS.
  final String? accountId;
  final String reason;
  const AccountResolution(this.accountId, this.reason);
  bool get skip => accountId == null;
}

class BankAccountsNotifier extends Notifier<BankAccountsState> {
  static const _prefsKeyFilter = 'account_filter'; // read by Kotlin receiver
  final _uuid = const Uuid();

  DatabaseService get _db => ref.read(databaseProvider.notifier).databaseService;

  @override
  BankAccountsState build() {
    // Re-sync the native filter whenever the selected banks change.
    ref.listen(setupProvider.select((s) => s.selectedBankNames), (_, __) {
      _syncNativeFilter();
    });
    Future.microtask(refresh);
    return const BankAccountsState(isLoading: true);
  }

  // ─── Loading & balance maths ──────────────────────────────────────────────

  Future<void> refresh() async {
    if (!_db.isOpen) {
      state = const BankAccountsState();
      return;
    }
    final rows = await _db.fetchBankAccounts();
    final views = <BankAccountView>[];
    for (final row in rows) {
      views.add(await _computeView(BankAccount.fromMap(row)));
    }
    state = BankAccountsState(accounts: views);
    await _syncNativeFilter();
  }

  /// Balance = the newest anchor (typed balance or SMS "Avl Bal"), plus
  /// credits minus debits of this account after that anchor.
  Future<BankAccountView> _computeView(BankAccount a) async {
    final smsTx = await _db.fetchLatestBalanceForAccount(a.id);
    final smsAt = smsTx != null ? DateTime.tryParse(smsTx['date'] as String) : null;
    final smsBal = (smsTx?['balance'] as num?)?.toDouble();

    double? anchor;
    DateTime? anchorAt;
    String? source;

    if (smsBal != null && smsAt != null &&
        (a.manualBalanceAt == null || smsAt.isAfter(a.manualBalanceAt!))) {
      anchor = smsBal;
      anchorAt = smsAt;
      source = 'sms';
    } else if (a.manualBalance != null && a.manualBalanceAt != null) {
      anchor = a.manualBalance;
      anchorAt = a.manualBalanceAt;
      source = 'manual';
    }

    if (anchor == null || anchorAt == null) {
      return BankAccountView(account: a);
    }

    final net = await _db.netChangeForAccountSince(a.id, anchorAt.toIso8601String());
    return BankAccountView(
      account: a,
      balance: anchor + net,
      balanceAsOf: anchorAt,
      balanceSource: source,
    );
  }

  // ─── SMS matching ─────────────────────────────────────────────────────────

  /// Decides which saved account an SMS belongs to.
  ///  • No account/card number in the SMS → skip.
  ///  • Bank has saved accounts → link to the one whose account or debit card
  ///    number matches; otherwise skip.
  ///  • Bank has no saved account → learn the first account number from the
  ///    SMS (marked "detected" until the user confirms it).
  Future<AccountResolution> resolveForSms({
    required String bankName,
    required List<AccountRef> refs,
  }) async {
    if (refs.isEmpty) {
      return const AccountResolution(null, 'no account number in SMS');
    }
    if (!_db.isOpen) return const AccountResolution(null, 'database not open');

    final rows = await _db.fetchBankAccounts();
    final accounts = rows
        .map(BankAccount.fromMap)
        .where((a) => a.bankName == bankName)
        .toList();

    for (final a in accounts) {
      for (final r in refs) {
        if (a.knownNumbers.any((n) => AccountNumberExtractor.matches(n, r.digits))) {
          return AccountResolution(a.id, 'matched ${r.last4}');
        }
      }
    }

    if (accounts.isNotEmpty) {
      return AccountResolution(
          null, 'number ${refs.map((r) => r.last4).join("/")} not saved for $bankName');
    }

    // Nothing saved for this bank yet — learn the account number.
    final firstAccount = refs.where((r) => r.kind == AccountRefKind.account);
    if (firstAccount.isEmpty) {
      return const AccountResolution(null, 'only a card number, no account number');
    }
    final learned = BankAccount(
      id: _uuid.v4(),
      bankName: bankName,
      last4: firstAccount.first.last4,
      isConfirmed: false,
      createdAt: DateTime.now(),
    );
    await _db.upsertBankAccount(learned.toMap());
    print('🏦 [BankAccounts] Learned $bankName ••${learned.last4} from SMS.');
    Future.microtask(refresh);
    return AccountResolution(learned.id, 'learned ${learned.last4}');
  }

  // ─── User actions ─────────────────────────────────────────────────────────

  /// Adds an account. Returns an error message, or null on success.
  Future<String?> addAccount({
    required String bankName,
    required String last4,
    String? cardLast4,
    String? nickname,
    double? initialBalance,
  }) async {
    if (!_db.isOpen) return 'Database is not open';
    final exists = state.forBank(bankName).any((v) => v.account.last4 == last4);
    if (exists) return 'An account ending $last4 is already saved for $bankName';

    final now = DateTime.now();
    final account = BankAccount(
      id: _uuid.v4(),
      bankName: bankName,
      last4: last4,
      cardLast4: (cardLast4 == null || cardLast4.isEmpty) ? null : cardLast4,
      nickname: (nickname == null || nickname.trim().isEmpty) ? null : nickname.trim(),
      manualBalance: initialBalance,
      manualBalanceAt: initialBalance != null ? now : null,
      createdAt: now,
    );
    final ok = await _db.upsertBankAccount(account.toMap());
    if (!ok) return 'Could not save the account';

    await _linkPastTransactions(account);
    await refresh();
    return null;
  }

  Future<void> updateAccount({
    required BankAccount account,
    required String last4,
    String? cardLast4,
    String? nickname,
  }) async {
    await _db.updateBankAccount(account.id, {
      'last4': last4,
      'card_last4': (cardLast4 == null || cardLast4.isEmpty) ? null : cardLast4,
      'nickname': (nickname == null || nickname.trim().isEmpty) ? null : nickname.trim(),
      'is_confirmed': 1,
    });
    final updated = BankAccount.fromMap({
      ...account.toMap(),
      'last4': last4,
      'card_last4': cardLast4,
    });
    await _linkPastTransactions(updated);
    await refresh();
  }

  /// Sets the balance the user typed; it counts from now on.
  Future<void> setBalance(String accountId, double balance) async {
    await _db.updateBankAccount(accountId, {
      'manual_balance': balance,
      'manual_balance_at': DateTime.now().toIso8601String(),
    });
    await refresh();
  }

  Future<void> confirmAccount(String accountId) async {
    await _db.updateBankAccount(accountId, {'is_confirmed': 1});
    await refresh();
  }

  Future<void> deleteAccount(String accountId) async {
    await _db.deleteBankAccount(accountId);
    await refresh();
  }

  /// Links earlier SMS transactions of this bank whose number matches.
  Future<void> _linkPastTransactions(BankAccount account) async {
    final rows = await _db.fetchUnlinkedSmsTransactions(account.bankName);
    final ids = <String>[];
    for (final row in rows) {
      final refs = AccountNumberExtractor.extractAll(row['raw_sms'] as String? ?? '');
      final hit = refs.any((r) =>
          account.knownNumbers.any((n) => AccountNumberExtractor.matches(n, r.digits)));
      if (hit) ids.add(row['id'] as String);
    }
    await _db.linkTransactionsToAccount(ids, account.id);
    if (ids.isNotEmpty) {
      print('🏦 [BankAccounts] Linked ${ids.length} past transactions to ••${account.last4}.');
    }
  }

  // ─── Native (Kotlin) filter ───────────────────────────────────────────────

  /// Writes {senderId: [saved numbers]} for every selected bank so the
  /// Android receiver can drop non-matching SMS before showing the popup.
  /// An empty list means "nothing saved yet" (the app may learn it).
  Future<void> _syncNativeFilter() async {
    if (!_db.isOpen) return; // don't overwrite the filter with an empty list
    try {
      final banks = ref.read(setupProvider).selectedBankNames;
      final filter = <String, List<String>>{};
      for (final bank in banks) {
        final numbers = state
            .forBank(bank)
            .expand((v) => v.account.knownNumbers)
            .toSet()
            .toList();
        for (final id in kBankSenderIds[bank] ?? const <String>[]) {
          filter[id] = numbers;
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKeyFilter, jsonEncode(filter));
    } catch (e) {
      print('🏦 [BankAccounts] ⚠️ Could not sync native filter: $e');
    }
  }
}

final bankAccountsProvider =
    NotifierProvider<BankAccountsNotifier, BankAccountsState>(BankAccountsNotifier.new);
