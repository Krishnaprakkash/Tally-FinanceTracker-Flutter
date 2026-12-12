import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/features/recurring/schedule.dart';
import 'package:flutter_test/flutter_test.dart';

// The preview has to agree with private.next_occurrence in Postgres.
void main() {
  List<String> dates(
    RecurringFreq freq,
    String start, {
    int every = 1,
    int? day,
    String? from,
    String? end,
  }) => upcomingDates(
    freq: freq,
    interval: every,
    dayOfMonth: day,
    start: start,
    from: from ?? start,
    end: end,
    count: 3,
  );

  test('days and weeks count from the start date', () {
    expect(dates(RecurringFreq.daily, '2026-01-30', every: 3), [
      '2026-01-30',
      '2026-02-02',
      '2026-02-05',
    ]);
    expect(dates(RecurringFreq.weekly, '2026-01-05', every: 2), [
      '2026-01-05',
      '2026-01-19',
      '2026-02-02',
    ]);
    expect(
      dates(RecurringFreq.weekly, '2026-01-05', from: '2026-01-06').first,
      '2026-01-12',
    );
  });

  test('day 31 clamps to month end without drifting', () {
    expect(dates(RecurringFreq.monthly, '2026-01-31', day: 31), [
      '2026-01-31',
      '2026-02-28',
      '2026-03-31',
    ]);
  });

  test('the first monthly date is on or after the start date', () {
    expect(
      dates(RecurringFreq.monthly, '2026-01-15', day: 5).first,
      '2026-02-05',
    );
    expect(
      dates(RecurringFreq.monthly, '2026-01-15', day: 20).first,
      '2026-01-20',
    );
  });

  test('every N months counts from the start month', () {
    expect(
      dates(
        RecurringFreq.monthly,
        '2026-01-15',
        every: 3,
        day: 15,
        from: '2026-02-01',
      ),
      ['2026-04-15', '2026-07-15', '2026-10-15'],
    );
  });

  test('29 February clamps in other years', () {
    expect(dates(RecurringFreq.yearly, '2028-02-29'), [
      '2028-02-29',
      '2029-02-28',
      '2030-02-28',
    ]);
  });

  test('stops at the end date, inclusive', () {
    expect(dates(RecurringFreq.daily, '2026-01-01', end: '2026-01-02'), [
      '2026-01-01',
      '2026-01-02',
    ]);
  });
}
