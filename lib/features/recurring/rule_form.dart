import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/vault_time.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../../data/sync/sync_providers.dart';
import '../auth/session_provider.dart';
import '../transactions/template_fields.dart';
import '../transactions/transaction_draft.dart';
import 'rules_repository.dart';
import 'schedule.dart';

/// Refunds are one-off, so they are not offered.
const _types = [
  TransactionType.expense,
  TransactionType.income,
  TransactionType.transfer,
];

/// Add a recurring transaction, or edit [rule]. Saving needs a connection.
class RuleFormScreen extends ConsumerStatefulWidget {
  const RuleFormScreen({super.key, this.rule});
  final RecurringRule? rule;

  @override
  ConsumerState<RuleFormScreen> createState() => _RuleFormState();
}

class _RuleFormState extends ConsumerState<RuleFormScreen> {
  late final _existing = widget.rule;
  late final _id = _existing?.id ?? newId();
  late final _amount = TextEditingController(
      text: _existing == null
          ? ''
          : formatPaise(_existing.amountMinor, symbol: false));
  late final _note = TextEditingController(text: _existing?.note);
  late final _interval =
      TextEditingController(text: '${_existing?.intervalN ?? 1}');
  late final _day =
      TextEditingController(text: _existing?.dayOfMonth?.toString());
  late TransactionType _type = _existing?.type ?? TransactionType.expense;
  late String? _accountId = _existing?.accountId;
  late String? _toAccountId = _existing?.toAccountId;
  late String? _categoryId = _existing?.categoryId;
  late RecurringFreq _freq = _existing?.freq ?? RecurringFreq.monthly;

  /// Null means today.
  late String? _start = _existing?.startOn;
  late String? _end = _existing?.endOn;

  /// The date of the last transaction this rule made.
  String? _lastGenerated;
  Set<TxnError> _errors = const {};
  bool _scheduleChecked = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_existing == null) {
      _prefillAccount();
    } else {
      _loadLastGenerated();
    }
  }

  Future<void> _prefillAccount() async {
    final me = ref.read(sessionProvider).value;
    if (me == null) return;
    final id =
        await ref.read(databaseProvider).defaultAccountId(me.memberId);
    if (mounted && _accountId == null) setState(() => _accountId = id);
  }

  Future<void> _loadLastGenerated() async {
    final date = await ref.read(databaseProvider).lastOccurrence(_id);
    if (mounted) setState(() => _lastGenerated = date);
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _interval.dispose();
    _day.dispose();
    super.dispose();
  }

  String get _today => vaultToday(
          ref.read(vaultTimezoneProvider).value ?? defaultVaultTimezone)
      .toString();

  String get _startOn => _start ?? _today;

  int? get _intervalN {
    final n = int.tryParse(_interval.text);
    return n != null && n >= 1 && n <= 1000 ? n : null;
  }

  /// A blank day follows the start date.
  int? get _dayOfMonth {
    if (_day.text.isEmpty) return DateTime.parse(_startOn).day;
    final d = int.tryParse(_day.text);
    return d != null && d >= 1 && d <= 31 ? d : null;
  }

  bool get _dayOk => _freq != RecurringFreq.monthly || _dayOfMonth != null;

  bool get _endOk => _end == null || _end!.compareTo(_startOn) >= 0;

  /// Runs a server write, then pulls so the local copy catches up.
  Future<void> _write(Future<void> Function(RulesRepository repo) action) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final sync = ref.read(syncProvider.notifier);
    try {
      await action(ref.read(rulesRepositoryProvider));
    } on RuleFailure catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      if (mounted) setState(() => _busy = false);
      return;
    }
    await sync.syncNow();
    if (mounted) navigator.pop();
  }

  Future<void> _save(List<Category> choices, Set<String> openAccounts) async {
    String? open(String? id) => openAccounts.contains(id) ? id : null;
    final draft = TxnDraft(
      type: _type,
      amountMinor: parseAmountToPaise(_amount.text),
      accountId: open(_accountId),
      toAccountId: open(_toAccountId),
      category: choices.where((c) => c.id == _categoryId).firstOrNull,
      occurredOn: _startOn,
    );
    final errors = draft.validate();
    setState(() {
      _errors = errors;
      _scheduleChecked = true;
    });
    final interval = _intervalN;
    if (errors.isNotEmpty || interval == null || !_dayOk || !_endOk) return;

    final isTransfer = _type == TransactionType.transfer;
    final note = _note.text.trim();
    final input = RuleInput(
      type: _type,
      amountMinor: draft.amountMinor!,
      accountId: draft.accountId!,
      toAccountId: isTransfer ? draft.toAccountId : null,
      categoryId: isTransfer ? null : draft.category!.id,
      note: note.isEmpty ? null : note,
      freq: _freq,
      interval: interval,
      dayOfMonth: _freq == RecurringFreq.monthly ? _dayOfMonth : null,
      startOn: _startOn,
      endOn: _end,
    );
    await _write((repo) => _existing == null
        ? repo.create(_id, input)
        : repo.update(_id, input));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this recurring transaction?'),
        content: const Text('No new ones will be created. The transactions it '
            'already made stay.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _write((repo) => repo.delete(_id));
  }

  Future<String?> _pickDate(String current, String earliest) async {
    final initial = DateTime.parse(current);
    final first = DateTime.parse(earliest);
    final last = DateTime(DateTime.parse(_today).year + 50, 12, 31);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: initial.isBefore(first) ? initial : first,
      lastDate: last,
      currentDate: DateTime.parse(_today),
    );
    if (picked == null) return null;
    return CalendarDate(picked.year, picked.month, picked.day).toString();
  }

  /// What saving will do, matching how the server picks the first date.
  String _preview() {
    final interval = _intervalN;
    if (interval == null || !_dayOk || !_endOk) return '';
    final today = _today;
    // A new rule fills in from its start date. A changed one carries on from
    // today, after anything already made.
    var from = _startOn;
    if (_existing != null) {
      final last = _lastGenerated;
      final afterLast = last == null ? today : addDays(last, 1);
      from = afterLast.compareTo(today) > 0 ? afterLast : today;
    }
    final day = _dayOfMonth;
    List<String> dates(String from, int count) => upcomingDates(
        freq: _freq,
        interval: interval,
        dayOfMonth: day,
        start: _startOn,
        from: from,
        end: _end,
        count: count);

    // A year of daily dates is the most a new rule can have behind it.
    final due = dates(from, 400).where((d) => d.compareTo(today) <= 0).length;
    final later = dates(
        from.compareTo(today) > 0 ? from : addDays(today, 1), 4);
    return [
      describeSchedule(_freq, interval, day, _startOn),
      if (due > 0 && _existing?.active != false)
        due == 1
            ? '1 transaction will be added now.'
            : '$due transactions will be added now.',
      later.isEmpty
          ? 'No later dates.'
          : 'Next: ${later.map(formatRuleDate).join(', ')}',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final accounts = [
      for (final b in ref.watch(accountBalancesProvider).value ??
          const <AccountBalance>[])
        if (!b.account.closed) b.account,
    ];
    final categories =
        ref.watch(categoriesProvider).value ?? const <Category>[];
    final members =
        ref.watch(memberNamesProvider).value ?? const <String, Member>{};
    ref.watch(vaultTimezoneProvider);
    final me = ref.watch(sessionProvider).value?.memberId;
    final theme = Theme.of(context);
    final existing = _existing;

    // The server refuses closed rows, so they are never offered.
    final choices = categories
        .where((c) => c.kind == _type.categoryKind && !c.closed)
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final isTransfer = _type == TransactionType.transfer;
    final yearAgo = addDays(_today, -365);
    final preview = _preview();

    return Scaffold(
      appBar: AppBar(
        title: Text(existing == null ? 'New recurring' : 'Edit recurring'),
        actions: [
          if (existing != null)
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy ? null : _delete,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<TransactionType>(
            showSelectedIcon: false,
            segments: [
              for (final t in _types)
                ButtonSegment(value: t, label: Text(t.label)),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() {
              if (s.first.categoryKind != _type.categoryKind) _categoryId = null;
              _type = s.first;
              _errors = const {};
            }),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            autofocus: existing == null,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            style: theme.textTheme.headlineMedium,
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: '₹ ',
              errorText: _errors.contains(TxnError.amount)
                  ? 'Enter an amount above zero'
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          if (!isTransfer) ...[
            CategoryChips(
              choices: choices,
              selectedId: _categoryId,
              showError: _errors.contains(TxnError.category),
              onSelected: (id) => setState(() => _categoryId = id),
            ),
            const SizedBox(height: 16),
          ],
          AccountPicker(
            label: isTransfer
                ? 'From'
                : _type == TransactionType.expense
                    ? 'Paid from'
                    : 'Into',
            value: _accountId,
            options: accounts,
            members: members,
            myMemberId: me,
            error: _errors.contains(TxnError.account)
                ? 'Pick an account'
                : null,
            onChanged: (id) => setState(() {
              _accountId = id;
              if (_toAccountId == id) _toAccountId = null;
            }),
          ),
          if (isTransfer) ...[
            const SizedBox(height: 16),
            AccountPicker(
              label: 'To',
              value: _toAccountId,
              options: accounts.where((a) => a.id != _accountId).toList(),
              members: members,
              myMemberId: me,
              error: _errors.contains(TxnError.toAccount) ||
                      _errors.contains(TxnError.sameAccount)
                  ? 'Pick another account'
                  : null,
              onChanged: (id) => setState(() => _toAccountId = id),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                child: TextField(
                  controller: _interval,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: 'Every',
                    errorText: _intervalN == null ? '1–1000' : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: DropdownButtonFormField<RecurringFreq>(
                  initialValue: _freq,
                  decoration: const InputDecoration(labelText: 'Period'),
                  items: const [
                    DropdownMenuItem(
                        value: RecurringFreq.daily, child: Text('Days')),
                    DropdownMenuItem(
                        value: RecurringFreq.weekly, child: Text('Weeks')),
                    DropdownMenuItem(
                        value: RecurringFreq.monthly, child: Text('Months')),
                    DropdownMenuItem(
                        value: RecurringFreq.yearly, child: Text('Years')),
                  ],
                  onChanged: (f) => setState(() => _freq = f ?? _freq),
                ),
              ),
            ],
          ),
          if (_freq == RecurringFreq.monthly) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _day,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Day of month',
                hintText: '${DateTime.parse(_startOn).day}',
                floatingLabelBehavior: FloatingLabelBehavior.always,
                helperText: '31 means the last day in shorter months',
                errorText: _dayOk ? null : 'Enter a day from 1 to 31',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: Text(
                'Starts ${_startOn == _today ? 'today' : formatRuleDate(_startOn)}'),
            onTap: () async {
              final date = await _pickDate(_startOn, yearAgo);
              if (date != null && mounted) setState(() => _start = date);
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_busy),
            title: Text(
                _end == null ? 'No end date' : 'Ends ${formatRuleDate(_end!)}'),
            subtitle: _scheduleChecked && !_endOk
                ? Text('The end date is before the start date',
                    style: TextStyle(color: theme.colorScheme.error))
                : null,
            trailing: _end == null
                ? null
                : IconButton(
                    tooltip: 'Remove end date',
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() => _end = null),
                  ),
            onTap: () async {
              final date = await _pickDate(_end ?? _startOn, _startOn);
              if (date != null && mounted) setState(() => _end = date);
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
          if (existing != null) ...[
            const SizedBox(height: 8),
            const Text(
                'Changes apply from now on. Past transactions stay as they are.'),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _busy
                ? null
                : () => _save(choices, {for (final a in accounts) a.id}),
            child: const Text('Save'),
          ),
          if (existing != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => _write((repo) =>
                      repo.setActive(_id, active: !existing.active)),
              icon: Icon(existing.active ? Icons.pause : Icons.play_arrow),
              label: Text(existing.active ? 'Pause' : 'Resume'),
            ),
          ],
        ],
      ),
    );
  }
}
