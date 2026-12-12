// Money is integer paise. No floating point anywhere in this file.

/// Formats [paise] as `₹1,23,456.78` (Indian lakh/crore grouping).
/// Negative values render as `-₹1,234.00`. Fraction is always two digits
/// unless [showFraction] is false.
String formatPaise(int paise, {bool showFraction = true, bool symbol = true}) {
  final negative = paise < 0;
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final fraction = (abs % 100).toString().padLeft(2, '0');
  final grouped = _groupIndian(rupees.toString());
  final body = showFraction ? '$grouped.$fraction' : grouped;
  return '${negative ? '-' : ''}${symbol ? '₹' : ''}$body';
}

/// A short form for chart axes: `₹500`, `₹1.5k`, `₹2L`, `₹1.2Cr`.
String formatPaiseCompact(int paise) {
  final rupees = paise.abs() ~/ 100;
  final (unit, suffix) = rupees >= 10000000
      ? (10000000, 'Cr')
      : rupees >= 100000
      ? (100000, 'L')
      : rupees >= 1000
      ? (1000, 'k')
      : (1, '');
  final tenths = (rupees * 10 + unit ~/ 2) ~/ unit;
  final number = tenths % 10 == 0
      ? '${tenths ~/ 10}'
      : '${tenths ~/ 10}.${tenths % 10}';
  return '${paise < 0 ? '-' : ''}₹$number$suffix';
}

String _groupIndian(String digits) {
  if (digits.length <= 3) return digits;
  final last3 = digits.substring(digits.length - 3);
  var rest = digits.substring(0, digits.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${parts.join(',')},$last3';
}

/// Like [parseAmountToPaise], but for an opening balance: blank or zero is 0.
/// Returns null when invalid.
int? parseBalanceToPaise(String input) {
  final s = input.replaceAll(RegExp(r'[₹,\s]'), '');
  if (s != '.' && RegExp(r'^0*(\.0{0,2})?$').hasMatch(s)) return 0;
  return parseAmountToPaise(input);
}

/// Like [parseBalanceToPaise], but a leading `-` is allowed (an overdrawn
/// account). Returns null when invalid.
int? parseSignedBalanceToPaise(String input) {
  final s = input.trim();
  if (s.startsWith('-')) {
    if (s.substring(1).trim().isEmpty) return null;
    final v = parseBalanceToPaise(s.substring(1));
    return v == null ? null : -v;
  }
  return parseBalanceToPaise(s);
}

/// Parses user-typed text into paise. Returns null when invalid or not
/// positive. Accepts `1234`, `1,234.5`, `₹ 1,23,456.78`, `.5`, `12.`.
/// More than two decimals is invalid (never silently rounded).
int? parseAmountToPaise(String input) {
  var s = input.trim().replaceAll('₹', '').replaceAll(',', '');
  s = s.replaceAll(RegExp(r'\s'), '');
  if (s.isEmpty) return null;
  final m = RegExp(r'^(\d*)(?:\.(\d{0,2}))?$').firstMatch(s);
  if (m == null) return null;
  final whole = m.group(1)!;
  final frac = m.group(2) ?? '';
  if (whole.isEmpty && frac.isEmpty) return null;
  // 18 digits would overflow int64 paise once multiplied by 100.
  if (whole.length > 16) return null;
  final paise =
      (whole.isEmpty ? 0 : int.parse(whole)) * 100 +
      (frac.isEmpty ? 0 : int.parse(frac.padRight(2, '0')));
  return paise > 0 ? paise : null;
}
