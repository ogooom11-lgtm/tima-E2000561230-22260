import 'package:flutter_test/flutter_test.dart';
import 'package:raseen_one/core/utils/fixed_decimal.dart';

void main() {
  FixedDecimal d(String value, [int scale = 2]) => FixedDecimal.parse(value, scale: scale);
  test('decimal addition is exact', () {
    expect((d('0.10') + d('0.20')).toString(), '0.30');
  });
  test('large balances preserve minor units', () {
    expect((d('9007199254740992.01') + d('0.01')).toString(), '9007199254740992.02');
  });
  test('exchange multiplication rounds half away from zero', () {
    expect(d('1.25').multiply(d('1.10'), resultScale: 2).toString(), '1.38');
    expect(d('-1.25').multiply(d('1.10'), resultScale: 2).toString(), '-1.38');
  });
  test('exchange division rounds at target precision', () {
    expect(d('100').divide(d('3'), resultScale: 2).toString(), '33.33');
  });
  test('invalid precision and zero division are rejected', () {
    expect(() => d('1.001'), throwsFormatException);
    expect(() => d('1').divide(d('0'), resultScale: 2), throwsArgumentError);
  });
  test('mixed scales require explicit conversion', () {
    expect(() => d('1') + d('1', 3), throwsArgumentError);
  });
}
