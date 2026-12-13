import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/bank_sender_ids.dart';
import '../../bank_accounts/services/account_number_extractor.dart';
import '../../database/providers/database_provider.dart';
import '../../setup/providers/setup_provider.dart';
import '../../transactions/providers/transaction_provider.dart';
import 'sms_debug_log.dart';

class BalanceResult {
  final String balance;
  final DateTime date;

  BalanceResult({required this.balance, required this.date});

  String get formattedDate {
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
}

/// Connects to the native Kotlin SmsBroadcastReceiver via a MethodChannel.
/// Must be initialized once from main.dart after ProviderScope is ready.
class SmsListenerService {
  static const _channel = MethodChannel('com.focusfin.sms/receiver');

  final Ref _ref;

  SmsListenerService(this._ref);

  bool _draining = false;

  // Native SmsStore rows being saved right now, and rows already saved in
  // this session, so a row delivered live and by a drain is saved once.
  final Set<int> _inFlight = {};
  final Set<int> _done = {};

  /// Call this once from main.dart to start listening for incoming bank SMS.
  void initialize({Future<void>? appReadyFuture}) {
    _channel.setMethodCallHandler((call) async {
      final args = Map<dynamic, dynamic>.from(call.arguments as Map);
      switch (call.method) {
        case 'onSmSReceived':
          // From the Android listener when there is no popup permission.
          await _handleRow(args, category: null, live: true);
        case 'onCategorySelected':
          // From the popup. An empty category means it was dismissed.
          await _handleRow(args, category: args['category'] as String?, live: true);
      }
      return null;
    });

    print('📡 [SmsListenerService] ✅ Listener active.');
    _drainAfter(appReadyFuture);
  }

  Future<void> _drainAfter(Future<void>? appReadyFuture) async {
    if (appReadyFuture != null) {
      print('📡 [SmsListenerService] ⏳ Waiting for DB + auth to be ready...');
      await appReadyFuture;
    }
    await drainQueues();
  }

  /// Saves SMS that Android kept while the app was closed or locked.
  /// Safe to call often (main.dart calls it on every resume).
  Future<void> drainQueues() async {
    if (_draining) return;
    _draining = true;
    try {
      // Safety net: pick up bank SMS in the inbox that both listeners missed.
      // Runs even while locked; found SMS wait natively until the DB opens.
      await _scanInbox('app opened');
      if (!_ref.read(databaseProvider.notifier).databaseService.isOpen) return;
      // Queues from older app versions (SharedPreferences).
      await _drainQueue('getAndClearMissedSmsQueue', withCategory: false);
      await _drainQueue('getAndClearCategoryQueue', withCategory: true);
      // Native durable inbox (SmsStore).
      await _drainNativeInbox();
    } finally {
      _draining = false;
    }
  }

  Future<void> _scanInbox(String reason) async {
    try {
      await _channel.invokeMethod('scanInbox', {'reason': reason});
    } catch (e) {
      print('📡 [SmsListenerService] ⚠️ scanInbox failed: $e');
    }
  }

  Future<void> _drainNativeInbox() async {
    try {
      final List<dynamic>? rows = await _channel.invokeMethod('getReadySms');
      if (rows == null || rows.isEmpty) return;
      print('📡 [SmsListenerService] 📥 getReadySms → ${rows.length} row(s).');
      for (final row in rows) {
        final args = Map<dynamic, dynamic>.from(row as Map);
        await _handleRow(args, category: args['category'] as String?);
      }
    } catch (e) {
      print('📡 [SmsListenerService] ⚠️ getReadySms failed: $e');
    }
  }

  /// Saves one native SmsStore row (live from Android or from a drain) and
  /// marks it processed so it is never saved twice or lost.
  Future<void> _handleRow(Map<dynamic, dynamic> args,
      {String? category, bool live = false}) async {
    final rowId = (args['rowId'] as num?)?.toInt();
    if (rowId == null) {
      await _routeSms(args, category: category, live: live);
      return;
    }
    if (_done.contains(rowId) || !_inFlight.add(rowId)) return;
    try {
      final finished = await _routeSms(args, category: category, live: live);
      if (finished) {
        _done.add(rowId);
        await _channel.invokeMethod('markSmsProcessed', {'ids': [rowId]});
      }
    } finally {
      _inFlight.remove(rowId);
    }
  }

  Future<void> _drainQueue(String method, {required bool withCategory}) async {
    try {
      final List<dynamic>? items = await _channel.invokeMethod(method);
      if (items == null || items.isEmpty) return;
      print('📡 [SmsListenerService] 📥 $method → ${items.length} item(s).');
      for (final item in items) {
        final args = Map<dynamic, dynamic>.from(item as Map);
        await _routeSms(args,
            category: withCategory ? args['category'] as String? : null);
      }
    } catch (e) {
      print('📡 [SmsListenerService] ⚠️ $method failed: $e');
    }
  }

  /// Turns one SMS (live or queued) into a saved transaction and writes what
  /// happened to the SMS activity log. When [live] and the database is still
  /// locked, throws so Android keeps the SMS in its queue for later.
  /// Returns true when the SMS is finished with (saved, or skipped for good),
  /// false when it should be tried again later.
  Future<bool> _routeSms(Map<dynamic, dynamic> args,
      {String? category, bool live = false}) async {
    final sender = (args['sender'] as String? ?? '').trim();
    final body = (args['body'] as String? ?? '').trim();
    final tsMs = (args['timestamp'] as num?)?.toInt();
    final cat = (category ?? '').trim();

    print('📡 [SmsListenerService] Processing SMS from sender="$sender" category="$cat"');

    final bankName = resolveBankName(sender) ?? await _bankFromContent(body);
    if (bankName == null) {
      await SmsDebugLog.add('Not saved: could not tell which bank this SMS is from');
      return true;
    }

    if (!_ref.read(databaseProvider.notifier).databaseService.isOpen) {
      if (live) {
        await SmsDebugLog.add('App is locked: $bankName SMS kept until you log in');
        throw PlatformException(code: 'DB_NOT_OPEN', message: 'database is locked');
      }
      await SmsDebugLog.add('Not saved: database is locked ($bankName SMS)');
      return false;
    }

    final receivedAt = tsMs != null
        ? DateTime.fromMillisecondsSinceEpoch(tsMs)
        : DateTime.now();

    final notifier = _ref.read(transactionProvider.notifier);
    final outcome = cat.isEmpty
        ? await notifier.handleIncomingSms(
            sender: sender, body: body, bankName: bankName, receivedAt: receivedAt)
        : await notifier.handleIncomingSmsWithCategory(
            sender: sender, body: body, bankName: bankName,
            category: cat, receivedAt: receivedAt);
    await SmsDebugLog.add(outcome);
    return true;
  }

  static const Map<String, List<String>> _bankShortNames = {
    'State Bank of India': ['SBI'],
    'Punjab National Bank': ['PNB'],
    'HDFC Bank': ['HDFC'],
    'ICICI Bank': ['ICICI'],
    'Axis Bank': ['Axis'],
    'Kotak Mahindra Bank': ['Kotak'],
    'Bank of Baroda': ['BOB', 'Baroda'],
    'Canara Bank': ['Canara'],
    'Union Bank of India': ['Union Bank'],
    'IndusInd Bank': ['IndusInd'],
    'Yes Bank': ['Yes Bank'],
    'IDFC First Bank': ['IDFC'],
    'Federal Bank': ['Federal'],
    'Bank of India': ['BOI'],
  };

  /// Fallback when the sender ID is not recognised: works out the bank from
  /// the user's selected banks, the SMS text, or a saved account number.
  Future<String?> _bankFromContent(String body) async {
    final selected = _ref.read(setupProvider).selectedBankNames;
    if (selected.length == 1) return selected.first;

    final lower = body.toLowerCase();
    // Longest names first so "Union Bank of India" wins over "Bank of India".
    final byLength = [...selected]..sort((a, b) => b.length.compareTo(a.length));
    for (final bank in byLength) {
      if (lower.contains(bank.toLowerCase())) return bank;
      for (final id in kBankSenderIds[bank] ?? const <String>[]) {
        if (lower.contains(id.toLowerCase())) return bank;
      }
      for (final short in _bankShortNames[bank] ?? const <String>[]) {
        final re = RegExp(r'\b' + RegExp.escape(short) + r'\b', caseSensitive: false);
        if (re.hasMatch(body)) return bank;
      }
    }

    final db = _ref.read(databaseProvider.notifier).databaseService;
    if (db.isOpen) {
      final refs = AccountNumberExtractor.extractAll(body);
      if (refs.isNotEmpty) {
        final rows = await db.fetchBankAccounts();
        for (final row in rows) {
          final saved = [row['last4'], row['card_last4']]
              .whereType<String>()
              .where((v) => v.isNotEmpty);
          for (final v in saved) {
            if (refs.any((r) => AccountNumberExtractor.matches(v, r.digits))) {
              return row['bank_name'] as String?;
            }
          }
        }
      }
    }

    return selected.isNotEmpty ? selected.first : null;
  }

  /// Which bank an SMS sender belongs to. Handles carrier prefixes
  /// ("VM-PNBSMS"), the newer TRAI suffixes ("JD-PNBSMS-S") and, like the
  /// Android listener, senders that only contain a known ID.
  static String? resolveBankName(String sender) {
    final raw = sender.trim().toUpperCase();
    final direct = kSenderIdToBankName[raw];
    if (direct != null) return direct;

    var id = raw.replaceAll(' ', '');
    final prefix = RegExp(r'^[A-Z]{2}-(.+)$').firstMatch(id);
    if (prefix != null) id = prefix.group(1)!;
    id = id.replaceFirst(RegExp(r'-[A-Z]$'), '');
    final stripped = kSenderIdToBankName[id];
    if (stripped != null) return stripped;

    final clean = raw.replaceAll(' ', '');
    for (final e in kSenderIdToBankName.entries) {
      final key = e.key.replaceAll(' ', '');
      if (clean.contains(key) || (clean.length >= 5 && key.contains(clean))) {
        return e.value;
      }
    }
    return null;
  }

  /// Fetches the latest balance by checking ALL known sender IDs for the given bank name.
  Future<BalanceResult?> getLatestBalance(String bankName) async {
    print('📡 [SmsListenerService] Starting getLatestBalance for bank: $bankName');

    try {
      // 1. Find all registered Sender IDs for this specific bank
      final senderIds = kBankSenderIds[bankName];

      if (senderIds == null || senderIds.isEmpty) {
        print('📡 [SmsListenerService] ❌ No sender IDs found in constants for: $bankName');
        return null;
      }

      print('📡 [SmsListenerService] Searching across ${senderIds.length} sender IDs: $senderIds');

      // 2. Ask Kotlin to fetch SMS for ALL of these sender IDs simultaneously
      final fetchFutures = senderIds.map((senderId) => _channel.invokeMethod<List<dynamic>>(
        'getSmsFromSender',
        {'sender': senderId, 'limit': 20}, // Limit 20 per ID is enough to find recent ones
      ));

      // Wait for all Kotlin queries to finish
      final resultsList = await Future.wait(fetchFutures);

      // 3. Combine all the fetched messages into a single list
      final List<Map<dynamic, dynamic>> allMessages = [];
      for (final result in resultsList) {
        if (result != null) {
          allMessages.addAll(result.cast<Map<dynamic, dynamic>>());
        }
      }

      print('📡 [SmsListenerService] Total combined messages fetched: ${allMessages.length}');

      if (allMessages.isEmpty) {
        print('📡 [SmsListenerService] ❌ No messages found for any $bankName sender IDs.');
        return null;
      }

      // 4. Sort the combined list by timestamp descending (Newest first)
      allMessages.sort((a, b) {
        final tsA = a['timestamp'] as int? ?? 0;
        final tsB = b['timestamp'] as int? ?? 0;
        return tsB.compareTo(tsA); // Descending order
      });

      // 5. Scan from newest to oldest to find the first valid balance
      for (int i = 0; i < allMessages.length; i++) {
        final msg = allMessages[i];
        final sender = (msg['sender'] as String? ?? '');
        final body   = (msg['body']   as String? ?? '');
        final tsMs   = msg['timestamp'] as int?;

        // Print preview (replacing newlines to keep logs clean)
        final bodyPreview = body.replaceAll('\n', ' ');
        print('📡 [SmsListenerService] --- Checking Message [$i] ---');
        print('📡 [SmsListenerService]   Sender : $sender');
        print('📡 [SmsListenerService]   Body   : ${bodyPreview.length > 60 ? '${bodyPreview.substring(0, 60)}...' : bodyPreview}');

        final balance = _parseBalance(body);

        if (balance != null) {
          print('📡 [SmsListenerService] ✅ Balance found: $balance');

          final smsDate = tsMs != null
              ? DateTime.fromMillisecondsSinceEpoch(tsMs)
              : DateTime.now();

          return BalanceResult(balance: balance, date: smsDate);
        } else {
          print('📡 [SmsListenerService]   ⚠️ No balance pattern matched in this message');
        }
      }

      print('📡 [SmsListenerService] ❌ No balance found in any of the fetched messages');
      return null;

    } catch (e, stack) {
      print('📡 [SmsListenerService] ❌ Exception: $e');
      print('📡 [SmsListenerService] StackTrace: $stack');
      return null;
    }
  }

  String? _parseBalance(String body) {
    final patterns = [
      RegExp(r'Available\s*Bal\s*INR\s*([\d,]+\.?\d*)', caseSensitive: false),
      RegExp(r'Bal\s*INR\s*([\d,]+\.?\d*)', caseSensitive: false),
      RegExp(r'Bal[:\s]+INR\s*([\d,]+\.?\d*)', caseSensitive: false),
      RegExp(r'Balance[:\s]+INR\s*([\d,]+\.?\d*)', caseSensitive: false),
      RegExp(r'Avl\s*Bal[:\s]+INR\s*([\d,]+\.?\d*)', caseSensitive: false),
      RegExp(r'INR\s*([\d,]+\.?\d*)\s*Cr', caseSensitive: false),
      RegExp(r'Bal\s*Rs\.?\s*([\d,]+\.?\d*)', caseSensitive: false),
    ];

    for (int i = 0; i < patterns.length; i++) {
      final match = patterns[i].firstMatch(body);
      if (match != null) {
        return match.group(1);
      }
    }
    return null;
  }
}

/// Provider so it can be accessed across the app if needed
final smsListenerServiceProvider = Provider<SmsListenerService>((ref) {
  print('📡 [SmsListenerService] Provider created.');
  return SmsListenerService(ref);
});