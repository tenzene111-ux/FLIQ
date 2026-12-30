import 'package:fliq_mobile/core/ui/coin.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('money is shown in ngultrum', () {
    expect(money(0), 'Nu. 0');
    expect(money(50), 'Nu. 0.50');
    expect(money(100000), 'Nu. 1,000');
    expect(money(123456705), 'Nu. 1,234,567.05');
  });
}
