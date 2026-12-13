/// Pulls masked account / card numbers out of Indian bank SMS bodies and
/// decides whether an SMS belongs to a credit card.
///
/// Handles shapes such as:
///   A/c XX1234, A/C***1234, A/c no. XXXXXXXX1234, Acct ending 1234,
///   account no. ending with 1234, AC X1234, a/c *123 (3-digit masks),
///   Debit Card XX1234, Card ending 1234, and bare masks like ****1234,
///   xxxx1234 or XX1234.
///
/// Only digits that sit next to an account/card keyword or behind a mask are
/// read, so amounts, OTPs and UPI reference numbers are never picked up.
library;

enum AccountRefKind { account, card }

class AccountRef {
  /// Digits as they appear in the SMS (3–6+ digits, mask removed).
  final String digits;
  final AccountRefKind kind;
  final int position;

  const AccountRef(this.digits, this.kind, this.position);

  /// The last 4 digits (or fewer when the bank masks down to 3).
  String get last4 =>
      digits.length > 4 ? digits.substring(digits.length - 4) : digits;

  @override
  String toString() => 'AccountRef($last4, $kind)';
}

class AccountNumberExtractor {
  AccountNumberExtractor._();

  // Words that introduce an account number.
  static const _accountKw =
      r'(?:\ba\/c\b|\ba\.c\.|\bacct\b|\bacc\b|\baccount\b|\bac\b)';
  // Optional "no." / "number" and "ending (with|in)" parts, then a mask.
  static const _tail =
      r'\.?\s*(?:no\.?|number|num\.?)?\s*(?:ending\s*(?:with|in)?|ends\s*with)?'
      r'\s*[:\-#]?\s*[x*#.]*\s*(\d{3,})(?!\d)';

  static final _accountRe =
      RegExp('$_accountKw$_tail', caseSensitive: false);
  static final _cardRe = RegExp(r'\bcard\b' + _tail, caseSensitive: false);

  // Bare masks: ****1234, xxxx1234, XX1234 (at least 2 mask chars).
  static final _maskRe =
      RegExp(r'(?:^|[^a-z0-9])[x*]{2,}(\d{3,6})(?!\d)', caseSensitive: false);

  static final _creditCardRe = RegExp(
    r'credit\s*card|\bcr\.?\s*card\b|\bcc\s*(?:no|ending|xx)',
    caseSensitive: false,
  );

  /// All account/card numbers found in [body], in the order they appear.
  static List<AccountRef> extractAll(String body) {
    final refs = <AccountRef>[];
    final taken = <int>{}; // digit start offsets already used

    void add(RegExpMatch m, AccountRefKind kind) {
      final digits = m.group(1)!;
      final start = m.start + m.group(0)!.lastIndexOf(digits);
      if (taken.contains(start)) return;
      taken.add(start);
      refs.add(AccountRef(digits, kind, start));
    }

    for (final m in _accountRe.allMatches(body)) {
      add(m, AccountRefKind.account);
    }
    for (final m in _cardRe.allMatches(body)) {
      add(m, AccountRefKind.card);
    }
    for (final m in _maskRe.allMatches(body)) {
      // A bare mask right after the word "card" is a card number.
      final from = (m.start - 20).clamp(0, body.length);
      final before = body.substring(from, m.start).toLowerCase();
      add(m, before.contains('card') ? AccountRefKind.card : AccountRefKind.account);
    }

    refs.sort((a, b) => a.position.compareTo(b.position));
    return refs;
  }

  /// True when the SMS is about a credit card (spend, bill, statement) and
  /// not about money moving in a savings/current account. A savings debit
  /// that only *mentions* a credit card ("debited from A/c XX1234 towards
  /// Credit Card payment") is NOT a credit card SMS.
  static bool isCreditCardSms(String body) {
    if (!_creditCardRe.hasMatch(body)) return false;
    return !_accountRe.hasMatch(body);
  }

  /// Does a saved last-4 match what the SMS showed? Banks that mask down to
  /// 3 digits are matched on those 3; longer numbers on their last 4.
  static bool matches(String saved, String seenDigits) {
    if (saved.isEmpty || seenDigits.isEmpty) return false;
    if (seenDigits.length >= 4) {
      return saved == seenDigits.substring(seenDigits.length - 4);
    }
    return saved.endsWith(seenDigits);
  }
}
