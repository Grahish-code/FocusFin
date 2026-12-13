import 'package:FocusFin/features/sms/services/sms_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('plain, prefixed and suffixed sender IDs map to the bank', () {
    expect(SmsListenerService.resolveBankName('PNBSMS'), 'Punjab National Bank');
    expect(SmsListenerService.resolveBankName('VM-PNBSMS'), 'Punjab National Bank');
    expect(SmsListenerService.resolveBankName('JD-PNBSMS-S'), 'Punjab National Bank');
    expect(SmsListenerService.resolveBankName('AX-HDFCBK-T'), 'HDFC Bank');
  });

  test('test contact and phone numbers still map', () {
    expect(SmsListenerService.resolveBankName('Mummy Ji'), 'Test Bank (Chanda)');
    expect(SmsListenerService.resolveBankName('+919766276329'), 'Test Bank (Chanda)');
  });

  test('unknown sender is not a bank', () {
    expect(SmsListenerService.resolveBankName('Amazon'), isNull);
  });
}
