import 'package:finance_tracker/core/vault_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(initVaultTime);

  test('23:30 UTC is already the next day in IST', () {
    final now = DateTime.utc(2026, 3, 31, 23, 30);
    expect(
      vaultToday('Asia/Kolkata', now: now),
      const CalendarDate(2026, 4, 1),
    );
    expect(vaultToday('Etc/UTC', now: now), const CalendarDate(2026, 3, 31));
  });

  test('18:29 UTC is still same day in IST', () {
    final now = DateTime.utc(2026, 3, 31, 18, 29);
    expect(
      vaultToday('Asia/Kolkata', now: now),
      const CalendarDate(2026, 3, 31),
    );
  });

  test('month range is IST boundaries in UTC', () {
    final r = vaultMonthRange('Asia/Kolkata', 2026, 2);
    expect(r.start, DateTime.utc(2026, 1, 31, 18, 30));
    expect(r.end, DateTime.utc(2026, 2, 28, 18, 30));
  });

  test('december rolls into next year', () {
    final r = vaultMonthRange('Asia/Kolkata', 2026, 12);
    expect(r.end, DateTime.utc(2026, 12, 31, 18, 30));
    expect(r.start, DateTime.utc(2026, 11, 30, 18, 30));
  });

  test('leap february has 29 days', () {
    final r = vaultMonthRange('Etc/UTC', 2028, 2);
    expect(r.end.difference(r.start).inDays, 29);
  });

  test('vaultMonthOf uses vault zone', () {
    final m = vaultMonthOf('Asia/Kolkata', DateTime.utc(2026, 1, 31, 18, 30));
    expect((m.year, m.month), (2026, 2));
  });

  test('CalendarDate formats like postgres date', () {
    expect(const CalendarDate(2026, 4, 1).toString(), '2026-04-01');
  });
}
