/// One bank account the user tracks (a bank can have several).
class BankAccount {
  final String id;
  final String bankName;

  /// Last 4 digits of the account number.
  final String last4;

  /// Optional last 4 digits of the debit card linked to this account, so
  /// card-swipe SMS (which show the card number) still match.
  final String? cardLast4;

  final String? nickname;

  /// Balance the user typed in, and when they typed it.
  final double? manualBalance;
  final DateTime? manualBalanceAt;

  /// false when the app learned the number from an SMS and the user hasn't
  /// confirmed it yet.
  final bool isConfirmed;
  final DateTime createdAt;

  const BankAccount({
    required this.id,
    required this.bankName,
    required this.last4,
    this.cardLast4,
    this.nickname,
    this.manualBalance,
    this.manualBalanceAt,
    this.isConfirmed = true,
    required this.createdAt,
  });

  factory BankAccount.fromMap(Map<String, dynamic> m) => BankAccount(
        id: m['id'] as String,
        bankName: m['bank_name'] as String,
        last4: m['last4'] as String,
        cardLast4: m['card_last4'] as String?,
        nickname: m['nickname'] as String?,
        manualBalance: (m['manual_balance'] as num?)?.toDouble(),
        manualBalanceAt: m['manual_balance_at'] != null
            ? DateTime.tryParse(m['manual_balance_at'] as String)
            : null,
        isConfirmed: (m['is_confirmed'] as int? ?? 1) == 1,
        createdAt: DateTime.tryParse(m['created_at'] as String? ?? '') ??
            DateTime.now(),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'bank_name': bankName,
        'last4': last4,
        'card_last4': cardLast4,
        'nickname': nickname,
        'manual_balance': manualBalance,
        'manual_balance_at': manualBalanceAt?.toIso8601String(),
        'is_confirmed': isConfirmed ? 1 : 0,
        'created_at': createdAt.toIso8601String(),
      };

  /// All numbers an SMS may show for this account.
  List<String> get knownNumbers => [last4, if (cardLast4 != null && cardLast4!.isNotEmpty) cardLast4!];
}

/// An account plus its computed balance.
class BankAccountView {
  final BankAccount account;

  /// null when the app has no balance for this account yet.
  final double? balance;
  final DateTime? balanceAsOf;

  /// 'sms' when the latest anchor is an SMS "Avl Bal", 'manual' when it is
  /// the user's typed balance. Either way later transactions are applied.
  final String? balanceSource;

  const BankAccountView({
    required this.account,
    this.balance,
    this.balanceAsOf,
    this.balanceSource,
  });
}
