import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

const defaultVaultTimezone = 'Asia/Kolkata';

bool _initialised = false;

/// Loads the tz database. Call once at startup (and in tests).
void initVaultTime() {
  if (_initialised) return;
  tzdata.initializeTimeZones();
  _initialised = true;
}

/// A calendar date with no time or zone.
class CalendarDate implements Comparable<CalendarDate> {
  const CalendarDate(this.year, this.month, this.day);
  final int year, month, day;

  @override
  int compareTo(CalendarDate o) => year != o.year
      ? year.compareTo(o.year)
      : month != o.month
      ? month.compareTo(o.month)
      : day.compareTo(o.day);

  @override
  bool operator ==(Object other) =>
      other is CalendarDate &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  /// `yyyy-MM-dd`, matching the Postgres `date` format.
  @override
  String toString() =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';
}

/// "Today" in the vault's timezone, never the device's.
CalendarDate vaultToday(String timezone, {DateTime? now}) {
  initVaultTime();
  final loc = tz.getLocation(timezone);
  final t = now == null ? tz.TZDateTime.now(loc) : tz.TZDateTime.from(now, loc);
  return CalendarDate(t.year, t.month, t.day);
}

/// Half-open UTC range `[start, end)` covering a calendar month in the
/// vault's timezone. Use for budgets and charts.
({DateTime start, DateTime end}) vaultMonthRange(
  String timezone,
  int year,
  int month,
) {
  initVaultTime();
  final loc = tz.getLocation(timezone);
  // TZDateTime normalises month 13 to January of the next year.
  final start = tz.TZDateTime(loc, year, month, 1).toUtc();
  final end = tz.TZDateTime(loc, year, month + 1, 1).toUtc();
  return (start: start, end: end);
}

/// The vault-local (year, month) containing [instant].
({int year, int month}) vaultMonthOf(String timezone, DateTime instant) {
  initVaultTime();
  final t = tz.TZDateTime.from(instant, tz.getLocation(timezone));
  return (year: t.year, month: t.month);
}
