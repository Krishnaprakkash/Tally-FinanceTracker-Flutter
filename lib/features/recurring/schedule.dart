import 'package:intl/intl.dart';

import '../../data/db/enums.dart';

// Dates are `yyyy-MM-dd` text. These only preview a rule: occurrences are
// created by the server, never here.

String _format(DateTime d) => d.toIso8601String().substring(0, 10);

DateTime _parse(String date) => DateTime.parse('${date}T00:00:00Z');

String addDays(String date, int days) {
  final d = _parse(date);
  return _format(DateTime.utc(d.year, d.month, d.day + days));
}

/// First occurrence on or after [from] (and never before [start]). Mirrors
/// `private.next_occurrence` in Postgres: always counted from [start], and a day
/// past the end of a month becomes the month's last day.
String nextOccurrence({
  required RecurringFreq freq,
  required int interval,
  required int? dayOfMonth,
  required String start,
  required String from,
}) {
  final first = _parse(start);
  final after = _parse(from.compareTo(start) < 0 ? start : from);

  if (freq == RecurringFreq.daily || freq == RecurringFreq.weekly) {
    final step = interval * (freq == RecurringFreq.weekly ? 7 : 1);
    final steps = (after.difference(first).inDays + step - 1) ~/ step;
    return _format(
      DateTime.utc(first.year, first.month, first.day + steps * step),
    );
  }

  final step = interval * (freq == RecurringFreq.yearly ? 12 : 1); // months
  final day = freq == RecurringFreq.monthly ? dayOfMonth! : first.day;
  var k = ((after.year - first.year) * 12 + after.month - first.month) ~/ step;
  while (true) {
    final month = DateTime.utc(first.year, first.month + k * step);
    final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
    final date = DateTime.utc(
      month.year,
      month.month,
      day < lastDay ? day : lastDay,
    );
    if (!date.isBefore(after)) return _format(date);
    k++;
  }
}

/// Up to [count] occurrences on or after [from], stopping at [end].
List<String> upcomingDates({
  required RecurringFreq freq,
  required int interval,
  required int? dayOfMonth,
  required String start,
  required String from,
  String? end,
  int count = 4,
}) {
  final dates = <String>[];
  var cursor = from;
  while (dates.length < count) {
    final next = nextOccurrence(
      freq: freq,
      interval: interval,
      dayOfMonth: dayOfMonth,
      start: start,
      from: cursor,
    );
    if (end != null && next.compareTo(end) > 0) break;
    dates.add(next);
    cursor = addDays(next, 1);
  }
  return dates;
}

String formatRuleDate(String date) =>
    DateFormat('d MMM yyyy').format(DateTime.parse(date));

/// "Every 2 weeks on Monday", "Every month on day 31".
String describeSchedule(
  RecurringFreq freq,
  int interval,
  int? dayOfMonth,
  String start,
) {
  String every(String unit) =>
      interval == 1 ? 'Every $unit' : 'Every $interval ${unit}s';
  final first = DateTime.parse(start);
  return switch (freq) {
    RecurringFreq.daily => every('day'),
    RecurringFreq.weekly =>
      '${every('week')} on ${DateFormat('EEEE').format(first)}',
    RecurringFreq.monthly => '${every('month')} on day $dayOfMonth',
    RecurringFreq.yearly =>
      '${every('year')} on ${DateFormat('d MMM').format(first)}',
  };
}
