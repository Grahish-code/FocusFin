import 'package:flutter_test/flutter_test.dart';
import 'package:FocusFin/features/bank_accounts/services/account_number_extractor.dart';

List<String> l4(String s) => AccountNumberExtractor.extractAll(s).map((r) => '${r.kind.name}:${r.last4}').toList();

void main() {
  test('account patterns', () {
    expect(l4('Rs.500.00 debited from A/c XX1234 on 24-11-26'), ['account:1234']);
    expect(l4('Your A/C***1234 is credited by INR 2,000.00'), ['account:1234']);
    expect(l4('A/c no. XXXXXXXX5678 debited for Rs 100'), ['account:5678']);
    expect(l4('INR 50 debited from Acct ending 4321'), ['account:4321']);
    expect(l4('account no. ending with 9876 credited'), ['account:9876']);
    expect(l4('Sent Rs.100 from Kotak Bank AC X1234 to abc@upi'), ['account:1234']);
    expect(l4('Your A/C XXXXX123456 Credited INR 500'), ['account:3456']);
    expect(l4('a/c *123 debited Rs 10'), ['account:123']);
    expect(l4('Rs 200 spent via ****1234 at AMAZON'), ['account:1234']);
    expect(l4('INR 99 paid xxxx4455 UPI Ref 412345678901'), ['account:4455']);
    expect(l4('Rs 500 debited from A/c XX1234 to A/c XX9876 Ref 123456789'), ['account:1234', 'account:9876']);
  });
  test('card patterns', () {
    expect(l4('Rs 300 spent on Debit Card XX7788 at DMART'), ['card:7788']);
    expect(l4('Card ending 1122 used for INR 450'), ['card:1122']);
  });
  test('no false positives', () {
    expect(l4('OTP 482913 for txn of Rs 1,234.00. Ref no 998877665544'), isEmpty);
    expect(l4('INR 1,234.00 credited to your account. Avl Bal INR 5,000'), isEmpty);
  });
  test('credit card detection', () {
    expect(AccountNumberExtractor.isCreditCardSms('Rs 500 spent on HDFC Bank Credit Card XX5678 at SWIGGY'), isTrue);
    expect(AccountNumberExtractor.isCreditCardSms('Rs 5000 debited from A/c XX1234 towards Credit Card payment'), isFalse);
    expect(AccountNumberExtractor.isCreditCardSms('Rs 500 debited from A/c XX1234'), isFalse);
  });
  test('matching', () {
    expect(AccountNumberExtractor.matches('1234', '1234'), isTrue);
    expect(AccountNumberExtractor.matches('1234', '991234'), isTrue);
    expect(AccountNumberExtractor.matches('1234', '234'), isTrue);
    expect(AccountNumberExtractor.matches('1234', '5678'), isFalse);
  });
}
