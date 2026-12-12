import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../../core/vault_time.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import 'schedule.dart';

// How often something repeats, shared by the recurring and transaction forms.
// The start date belongs to the form.

/// The schedule being edited. Notifies on every change, so the form that owns
/// it can rebuild.
class ScheduleController extends ChangeNotifier {
  ScheduleController([RecurringRule? rule])
    : interval = TextEditingController(text: '${rule?.intervalN ?? 1}'),
      day = TextEditingController(text: rule?.dayOfMonth?.toString()),
      _freq = rule?.freq ?? RecurringFreq.monthly,
      _endOn = rule?.endOn {
    interval.addListener(notifyListeners);
    day.addListener(notifyListeners);
  }

  final TextEditingController interval;
  final TextEditingController day;

  RecurringFreq _freq;
  RecurringFreq get freq => _freq;
  set freq(RecurringFreq value) {
    _freq = value;
    notifyListeners();
  }

  String? _endOn;
  String? get endOn => _endOn;
  set endOn(String? value) {
    _endOn = value;
    notifyListeners();
  }

  int? get intervalN {
    final n = int.tryParse(interval.text);
    return n != null && n >= 1 && n <= 1000 ? n : null;
  }

  /// A blank day follows the start date.
  int? dayOfMonth(String startOn) {
    if (day.text.isEmpty) return DateTime.parse(startOn).day;
    final d = int.tryParse(day.text);
    return d != null && d >= 1 && d <= 31 ? d : null;
  }

  bool dayOk(String startOn) =>
      _freq != RecurringFreq.monthly || dayOfMonth(startOn) != null;

  bool endOk(String startOn) =>
      _endOn == null || _endOn!.compareTo(startOn) >= 0;

  bool isValid(String startOn) =>
      intervalN != null && dayOk(startOn) && endOk(startOn);

  /// What saving will do, matching how the server picks the first date. [from]
  /// is the earliest date it can create. Blank while the schedule is invalid.
  String preview({
    required String startOn,
    required String today,
    required String from,
    bool addsNow = true,
  }) {
    if (!isValid(startOn)) return '';
    final n = intervalN!;
    final day = dayOfMonth(startOn);
    List<String> dates(String from, int count) => upcomingDates(
      freq: _freq,
      interval: n,
      dayOfMonth: day,
      start: startOn,
      from: from,
      end: _endOn,
      count: count,
    );

    // A year of daily dates is the most a new rule can have behind it.
    final due = dates(from, 400).where((d) => d.compareTo(today) <= 0).length;
    final later = dates(
      from.compareTo(today) > 0 ? from : addDays(today, 1),
      4,
    );
    return [
      describeSchedule(_freq, n, day, startOn),
      if (due > 0 && addsNow)
        due == 1
            ? '1 transaction will be added now.'
            : '$due transactions will be added now.',
      later.isEmpty
          ? 'No later dates.'
          : 'Next: ${later.map(formatRuleDate).join(', ')}',
    ].join('\n');
  }

  @override
  void dispose() {
    interval.dispose();
    day.dispose();
    super.dispose();
  }
}

/// A date picker for a rule, allowing dates from [earliest] on.
Future<String?> pickRuleDate(
  BuildContext context, {
  required String current,
  required String earliest,
  required String today,
}) async {
  final initial = DateTime.parse(current);
  final first = DateTime.parse(earliest);
  final last = DateTime(DateTime.parse(today).year + 50, 12, 31);
  final picked = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: initial.isBefore(first) ? initial : first,
    lastDate: last,
    currentDate: DateTime.parse(today),
  );
  if (picked == null) return null;
  return CalendarDate(picked.year, picked.month, picked.day).toString();
}

/// "Every N periods", the day of the month, the end date and a preview.
class ScheduleFields extends StatelessWidget {
  const ScheduleFields({
    super.key,
    required this.controller,
    required this.startOn,
    required this.today,
    required this.preview,
    required this.showErrors,
    this.startTile,
  });

  final ScheduleController controller;
  final String startOn;
  final String today;
  final String preview;

  /// Set once the user has tried to save.
  final bool showErrors;

  /// The start date, where the form doesn't show it elsewhere.
  final Widget? startTile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final end = controller.endOn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 96,
              child: TextField(
                controller: controller.interval,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Every',
                  errorText: controller.intervalN == null ? '1–1000' : null,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: DropdownButtonFormField<RecurringFreq>(
                initialValue: controller.freq,
                decoration: const InputDecoration(labelText: 'Period'),
                items: const [
                  DropdownMenuItem(
                    value: RecurringFreq.daily,
                    child: Text('Days'),
                  ),
                  DropdownMenuItem(
                    value: RecurringFreq.weekly,
                    child: Text('Weeks'),
                  ),
                  DropdownMenuItem(
                    value: RecurringFreq.monthly,
                    child: Text('Months'),
                  ),
                  DropdownMenuItem(
                    value: RecurringFreq.yearly,
                    child: Text('Years'),
                  ),
                ],
                onChanged: (f) => controller.freq = f ?? controller.freq,
              ),
            ),
          ],
        ),
        if (controller.freq == RecurringFreq.monthly) ...[
          const SizedBox(height: 16),
          TextField(
            controller: controller.day,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: 'Day of month',
              hintText: '${DateTime.parse(startOn).day}',
              floatingLabelBehavior: FloatingLabelBehavior.always,
              helperText: '31 means the last day in shorter months',
              errorText: controller.dayOk(startOn)
                  ? null
                  : 'Enter a day from 1 to 31',
            ),
          ),
        ],
        const SizedBox(height: 8),
        ?startTile,
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_busy),
          title: Text(
            controller.endOn == null
                ? 'No end date'
                : 'Ends ${formatRuleDate(controller.endOn!)}',
          ),
          subtitle: showErrors && !controller.endOk(startOn)
              ? Text(
                  'The end date is before the start date',
                  style: TextStyle(color: theme.colorScheme.error),
                )
              : null,
          trailing: end == null
              ? null
              : IconButton(
                  tooltip: 'Remove end date',
                  icon: const Icon(Icons.clear),
                  onPressed: () => controller.endOn = null,
                ),
          onTap: () async {
            final date = await pickRuleDate(
              context,
              current: controller.endOn ?? startOn,
              earliest: startOn,
              today: today,
            );
            if (date != null && context.mounted) controller.endOn = date;
          },
        ),
        if (preview.isNotEmpty) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(preview),
            ),
          ),
        ],
      ],
    );
  }
}
