import 'package:finance_tracker/core/money.dart';
import 'package:finance_tracker/features/home/axis_scale.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the axis has round steps and holds negative values', () {
    expect(axisScale([4300000, 12000000]), (
      min: 0,
      max: 15000000,
      step: 5000000,
    ));
    expect(axisScale([-20000, 90000]), (min: -50000, max: 100000, step: 50000));
    expect(axisScale([0, 0]), (min: 0, max: 10000, step: 10000));
  });

  test('compact amounts use Indian units', () {
    expect(formatPaiseCompact(0), '₹0');
    expect(formatPaiseCompact(50000), '₹500');
    expect(formatPaiseCompact(150000), '₹1.5k');
    expect(formatPaiseCompact(20000000), '₹2L');
    expect(formatPaiseCompact(-1200000000), '-₹1.2Cr');
  });
}
