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
import 'schedule_fields.dart';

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
        : formatPaise(_existing.amountMinor, symbol: false),
  );
  late final _note = TextEditingController(text: _existing?.note);
  late TransactionType _type = _existing?.type ?? TransactionType.expense;
  late String? _accountId = _existing?.accountId;
  late String? _toAccountId = _existing?.toAccountId;
  late String? _categoryId = _existing?.categoryId;
  late final _schedule = ScheduleController(_existing);

  /// Null means today.
  late String? _start = _existing?.startOn;

  /// The date of the last transaction this rule made.
  String? _lastGenerated;
  Set<TxnError> _errors = const {};
  bool _scheduleChecked = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _schedule.addListener(() => setState(() {}));
    if (_existing == null) {
      _prefillAccount();
    } else {
      _loadLastGenerated();
    }
  }

  Future<void> _prefillAccount() async {
    final me = ref.read(sessionProvider).value;
    if (me == null) return;
    final id = await ref.read(databaseProvider).defaultAccountId(me.memberId);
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
    _schedule.dispose();
    super.dispose();
  }

  String get _today =>
      vaultToday(ref.read(vaultTimezoneProvider).value ?? defaultVaultTimezone)
          .toString();

  String get _startOn => _start ?? _today;

  /// Runs a server write, then pulls so the local copy catches up.
  Future<void> _write(
    Future<void> Function(RulesRepository repo) action,
  ) async {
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
    if (errors.isNotEmpty || !_schedule.isValid(_startOn)) return;

    final isTransfer = _type == TransactionType.transfer;
    final note = _note.text.trim();
    final input = RuleInput(
      type: _type,
      amountMinor: draft.amountMinor!,
      accountId: draft.accountId!,
      toAccountId: isTransfer ? draft.toAccountId : null,
      categoryId: isTransfer ? null : draft.category!.id,
      note: note.isEmpty ? null : note,
      freq: _schedule.freq,
      interval: _schedule.intervalN!,
      dayOfMonth: _schedule.freq == RecurringFreq.monthly
          ? _schedule.dayOfMonth(_startOn)
          : null,
      startOn: _startOn,
      endOn: _schedule.endOn,
    );
    await _write(
      (repo) =>
          _existing == null ? repo.create(_id, input) : repo.update(_id, input),
    );
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this recurring transaction?'),
        content: const Text(
          'No new ones will be created. The transactions it '
          'already made stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _write((repo) => repo.delete(_id));
  }

  String _preview() {
    final today = _today;
    // A new rule fills in from its start date. A changed one carries on from
    // today, after anything already made.
    var from = _startOn;
    if (_existing != null) {
      final last = _lastGenerated;
      final afterLast = last == null ? today : addDays(last, 1);
      from = afterLast.compareTo(today) > 0 ? afterLast : today;
    }
    return _schedule.preview(
      startOn: _startOn,
      today: today,
      from: from,
      addsNow: _existing?.active != false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final accounts = [
      for (final b
          in ref.watch(accountBalancesProvider).value ??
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
    final choices =
        categories
            .where((c) => c.kind == _type.categoryKind && !c.closed)
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
    final isTransfer = _type == TransactionType.transfer;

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
              if (s.first.categoryKind != _type.categoryKind) {
                _categoryId = null;
              }
              _type = s.first;
              _errors = const {};
            }),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            autofocus: existing == null,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
              error:
                  _errors.contains(TxnError.toAccount) ||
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
          ScheduleFields(
            controller: _schedule,
            startOn: _startOn,
            today: _today,
            preview: _preview(),
            showErrors: _scheduleChecked,
            startTile: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event),
              title: Text(
                'Starts ${_startOn == _today ? 'today' : formatRuleDate(_startOn)}',
              ),
              onTap: () async {
                final date = await pickRuleDate(
                  context,
                  current: _startOn,
                  earliest: addDays(_today, -365),
                  today: _today,
                );
                if (date != null && mounted) setState(() => _start = date);
              },
            ),
          ),
          if (existing != null) ...[
            const SizedBox(height: 8),
            const Text(
              'Changes apply from now on. Past transactions stay as they are.',
            ),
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
                  : () => _write(
                      (repo) => repo.setActive(_id, active: !existing.active),
                    ),
              icon: Icon(existing.active ? Icons.pause : Icons.play_arrow),
              label: Text(existing.active ? 'Pause' : 'Resume'),
            ),
          ],
        ],
      ),
    );
  }
}
