import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/sms_service.dart';
import '../../database/providers/database_provider.dart'; // Add this import!
import '../../bank_accounts/providers/bank_accounts_provider.dart';
import '../../../core/utils/inr_format.dart';

class BalanceState {
  final String? balance;
  final String? dateFormatted;
  final bool isLoading;
  final String? error;

  /// Per-account mode: how many saved accounts there are and how many of
  /// them have a known balance. Both 0 when the old single-balance path runs.
  final int accountCount;
  final int knownAccountCount;

  BalanceState({
    this.balance,
    this.dateFormatted,
    this.isLoading = false,
    this.error,
    this.accountCount = 0,
    this.knownAccountCount = 0,
  });

  int get missingAccountCount => accountCount - knownAccountCount;

  BalanceState copyWith({
    String? balance,
    String? dateFormatted,
    bool? isLoading,
    String? error,
    int? accountCount,
    int? knownAccountCount,
  }) {
    return BalanceState(
      balance: balance ?? this.balance,
      dateFormatted: dateFormatted ?? this.dateFormatted,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      accountCount: accountCount ?? this.accountCount,
      knownAccountCount: knownAccountCount ?? this.knownAccountCount,
    );
  }
}

class BalanceNotifier extends Notifier<BalanceState> {
  @override
  BalanceState build() {
    print('⚙️ [BalanceNotifier] build() called — initializing and triggering fetchBalance()');
    Future.microtask(() => fetchBalance());
    return BalanceState(isLoading: true);
  }

  // Helper function to format DateTime nicely for the UI
  String _formatDate(DateTime date) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    final day = date.day;
    final month = months[date.month - 1];
    final year = date.year;

    String suffix = 'th';
    if (day % 10 == 1 && day != 11) suffix = 'st';
    else if (day % 10 == 2 && day != 12) suffix = 'nd';
    else if (day % 10 == 3 && day != 13) suffix = 'rd';

    return '$day$suffix $month $year';
  }

  /// Checks the SMS runtime permission (READ_SMS) and requests it if needed.
  /// Returns true only when the permission is granted.
  Future<bool> _ensureSmsPermission() async {
    var status = await Permission.sms.status;
    if (status.isGranted) return true;

    if (status.isPermanentlyDenied) {
      print('⚙️ [BalanceNotifier] ❌ SMS permission permanently denied — user must enable it in app settings.');
      return false;
    }

    print('⚙️ [BalanceNotifier] Requesting SMS permission...');
    status = await Permission.sms.request();
    print('⚙️ [BalanceNotifier] SMS permission status: $status');
    return status.isGranted;
  }

  Future<void> fetchBalance() async {
    print('⚙️ [BalanceNotifier] fetchBalance() started');
    state = BalanceState(isLoading: true);

    try {
      // ─────────────────────────────────────────────────────────────────
      // STRATEGY 1: FAST PATH - CHECK THE LOCAL DATABASE FIRST
      // ─────────────────────────────────────────────────────────────────
      final dbService = ref.read(databaseProvider.notifier).databaseService;

      // ─────────────────────────────────────────────────────────────────
      // STRATEGY 0: PER-ACCOUNT TOTAL (Profile > Bank Information)
      // ─────────────────────────────────────────────────────────────────
      if (dbService.isOpen) {
        final accountsNotifier = ref.read(bankAccountsProvider.notifier);
        await accountsNotifier.refresh();
        final accounts = ref.read(bankAccountsProvider);

        if (accounts.accounts.isNotEmpty) {
          final latest = accounts.latestAsOf;
          print('⚙️ [BalanceNotifier] ✅ Total of ${accounts.knownCount}/${accounts.accounts.length} accounts: ₹${accounts.totalKnownBalance}');
          state = BalanceState(
            isLoading: false,
            balance: accounts.knownCount > 0
                ? formatInr(accounts.totalKnownBalance)
                : null,
            dateFormatted: latest != null ? _formatDate(latest) : null,
            accountCount: accounts.accounts.length,
            knownAccountCount: accounts.knownCount,
          );
          return;
        }
      }

      if (dbService.isOpen) {
        final latestTx = await dbService.fetchLatestBalanceTransaction();

        if (latestTx != null) {
          final dbBalance = latestTx['balance'].toString();
          final dbDateStr = latestTx['date'] as String;
          final dbDate = DateTime.parse(dbDateStr);

          print('⚙️ [BalanceNotifier] ✅ Balance pulled from LOCAL DB: ₹$dbBalance');

          state = BalanceState(
            isLoading: false,
            balance: dbBalance,
            dateFormatted: _formatDate(dbDate),
          );
          return; // Exit early! No need to run native Kotlin code.
        }
      }

      // ─────────────────────────────────────────────────────────────────
      // STRATEGY 2: FALLBACK - DB IS EMPTY, FETCH FROM KOTLIN / SMS
      // ─────────────────────────────────────────────────────────────────
      print('⚙️ [BalanceNotifier] DB empty or no balance found. Falling back to native SMS read...');

      final prefs = await SharedPreferences.getInstance();
      final banksJson = prefs.getString('selected_bank_names');

      if (banksJson == null) {
        state = BalanceState(isLoading: false, error: 'Bank not configured');
        return;
      }

      final selectedBanks = List<String>.from(jsonDecode(banksJson));

      if (selectedBanks.isEmpty) {
        state = BalanceState(isLoading: false, error: 'No banks selected');
        return;
      }

      final primaryBankName = selectedBanks.first;

      // Reading the SMS inbox needs the READ_SMS runtime permission.
      // Ask for it here (shows the system dialog the first time).
      final hasSmsPermission = await _ensureSmsPermission();
      if (!hasSmsPermission) {
        state = BalanceState(isLoading: false, error: 'SMS permission denied');
        return;
      }

      final smsService = ref.read(smsListenerServiceProvider);
      final result = await smsService.getLatestBalance(primaryBankName);

      if (result == null) {
        state = BalanceState(isLoading: false, error: 'No balance found in SMS');
      } else {
        print('⚙️ [BalanceNotifier] ✅ Balance pulled from NATIVE SMS: ₹${result.balance}');
        state = BalanceState(
          isLoading: false,
          balance: result.balance,
          dateFormatted: result.formattedDate,
        );
      }

    } catch (e, stack) {
      print('⚙️ [BalanceNotifier] ❌ Unexpected exception: $e');
      print('⚙️ [BalanceNotifier] StackTrace: $stack');
      state = BalanceState(isLoading: false, error: 'Failed to read balance');
    }
  }
}

final balanceProvider = NotifierProvider<BalanceNotifier, BalanceState>(
  BalanceNotifier.new,
);