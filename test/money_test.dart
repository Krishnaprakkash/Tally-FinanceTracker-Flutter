import 'package:finance_tracker/core/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatPaise', () {
    test('indian grouping', () {
      expect(formatPaise(0), '₹0.00');
      expect(formatPaise(5), '₹0.05');
      expect(formatPaise(99999), '₹999.99');
      expect(formatPaise(100000), '₹1,000.00');
      expect(formatPaise(12345678), '₹1,23,456.78');
      expect(formatPaise(1000000000), '₹1,00,00,000.00');
      expect(formatPaise(123456789012), '₹1,23,45,67,890.12');
    });
    test('negative and options', () {
      expect(formatPaise(-12345678), '-₹1,23,456.78');
      expect(formatPaise(12345600, showFraction: false), '₹1,23,456');
      expect(formatPaise(100, symbol: false), '1.00');
    });
  });

  test('parseBalanceToPaise allows blank and zero', () {
    for (final zero in ['', '0', '₹ 0.00', '.0']) {
      expect(parseBalanceToPaise(zero), 0, reason: zero);
    }
    expect(parseBalanceToPaise('1,234.5'), 123450);
    for (final bad in ['.', '-5', 'abc', '0.001']) {
      expect(parseBalanceToPaise(bad), isNull, reason: bad);
    }
  });

  test('parseSignedBalanceToPaise allows a leading minus', () {
    expect(parseSignedBalanceToPaise('-1,234.5'), -123450);
    expect(parseSignedBalanceToPaise('-0'), 0);
    expect(parseSignedBalanceToPaise(''), 0);
    expect(parseSignedBalanceToPaise('50'), 5000);
    for (final bad in ['--5', '-', 'abc']) {
      expect(parseSignedBalanceToPaise(bad), isNull, reason: bad);
    }
  });

  group('parseAmountToPaise', () {
    test('valid inputs', () {
      expect(parseAmountToPaise('1234'), 123400);
      expect(parseAmountToPaise('1,234.5'), 123450);
      expect(parseAmountToPaise('₹ 1,23,456.78'), 12345678);
      expect(parseAmountToPaise('.5'), 50);
      expect(parseAmountToPaise('12.'), 1200);
      expect(parseAmountToPaise('0.07'), 7);
      expect(parseAmountToPaise('19.99'), 1999); // float would give 1998.99..
    });
    test('invalid inputs', () {
      expect(parseAmountToPaise(''), isNull);
      expect(parseAmountToPaise('.'), isNull);
      expect(parseAmountToPaise('0'), isNull);
      expect(parseAmountToPaise('-5'), isNull);
      expect(parseAmountToPaise('1.234'), isNull);
      expect(parseAmountToPaise('abc'), isNull);
      expect(parseAmountToPaise('1.2.3'), isNull);
      expect(parseAmountToPaise('99999999999999999'), isNull);
    });
    test('round trip', () {
      for (final p in [1, 99, 100, 12345678, 999999999999]) {
        expect(parseAmountToPaise(formatPaise(p)), p);
      }
    });
  });
}
