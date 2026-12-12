import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/vault_time.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../../data/sync/sync_providers.dart';
import '../auth/session_provider.dart';
import '../recurring/rule_form.dart';
import '../recurring/rules_repository.dart';
import '../recurring/schedule.dart';
import '../recurring/schedule_fields.dart';
import 'template_fields.dart';
import 'transaction_draft.dart';

/// Add a transaction, or edit [transaction]. Order follows how it is entered:
/// amount, date, category, account, then the optional note.
///
/// A new one can be set to repeat. That saves a recurring rule on the server
/// (online only), which creates the transactions; nothing is written locally.
class TransactionFormScreen extends ConsumerStatefulWidget {
  const TransactionFormScreen({super.key, this.transaction, this.initialType});
  final Txn? transaction;

  /// The type a new transaction starts on.
  final TransactionType? initialType;

  @override
  ConsumerState<TransactionFormScreen> createState() => _TransactionFormState();
}

class _TransactionFormState extends ConsumerState<TransactionFormScreen> {
  late final _existing = widget.transaction;
  late final _amount = TextEditingController(
    text: _existing == null
        ? ''
        : formatPaise(_existing.amountMinor, symbol: false),
  );
  late final _note = TextEditingController(text: _existing?.note);
  late TransactionType _type =
      _existing?.type ?? widget.initialType ?? TransactionType.expense;
  late String? _accountId = _existing?.accountId;
  late String? _toAccountId = _existing?.toAccountId;
  late String? _categoryId = _existing?.categoryId;

  /// Null means today.
  late String? _date = _existing?.occurredOn;
  Set<TxnError> _errors = const {};
  bool _saving = false;

  bool _repeat = false;
  final _schedule = ScheduleController();
  bool _scheduleChecked = false;

  /// Kept for the life of the form, so a retry after a lost reply updates the
  /// rule instead of making a second one.
  late final _ruleId = newId();

  bool get _canRepeat => _existing == null && _type != TransactionType.refund;

  bool get _repeating => _canRepeat && _repeat;

  @override
  void initState() {
    super.initState();
    _schedule.addListener(() => setState(() {}));
    if (_existing == null) _prefillAccount();
  }

  Future<void> _prefillAccount() async {
    final me = ref.read(sessionProvider).value;
    if (me == null) return;
    final id = await ref.read(databaseProvider).defaultAccountId(me.memberId);
    if (mounted && _accountId == null) setState(() => _accountId = id);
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

  TxnDraft _draft(List<Category> categories) => TxnDraft(
    type: _type,
    amountMinor: parseAmountToPaise(_amount.text),
    accountId: _accountId,
    toAccountId: _toAccountId,
    category: categories.where((c) => c.id == _categoryId).firstOrNull,
    occurredOn: _date ?? _today,
    note: _note.text,
  );

  Future<void> _save() async {
    final me = ref.read(sessionProvider).value;
    if (me == null) return;
    final draft = _draft(
      ref.read(categoriesProvider).value ?? const <Category>[],
    );
    final errors = draft.validate();
    setState(() {
      _errors = errors;
      _scheduleChecked = true;
    });
    if (errors.isNotEmpty) return;
    if (_repeating) {
      if (_schedule.isValid(draft.occurredOn)) await _saveRule(draft);
      return;
    }
    setState(() => _saving = true);

    final now = DateTime.now().toUtc();
    final base =
        _existing ??
        Txn(
          id: newId(),
          vaultId: me.vaultId,
          accountId: draft.accountId!,
          type: draft.type,
          amountMinor: draft.amountMinor!,
          occurredOn: draft.occurredOn,
          createdBy: me.memberId,
          clientModifiedAt: now,
          updatedAt: now,
        );
    await ref.read(localWriterProvider).saveTransaction(draft.applyTo(base));
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _saveRule(TxnDraft draft) async {
    final isTransfer = draft.type == TransactionType.transfer;
    final note = _note.text.trim();
    final input = RuleInput(
      type: draft.type,
      amountMinor: draft.amountMinor!,
      accountId: draft.accountId!,
      toAccountId: isTransfer ? draft.toAccountId : null,
      categoryId: isTransfer ? null : draft.category!.id,
      note: note.isEmpty ? null : note,
      freq: _schedule.freq,
      interval: _schedule.intervalN!,
      dayOfMonth: _schedule.freq == RecurringFreq.monthly
          ? _schedule.dayOfMonth(draft.occurredOn)
          : null,
      startOn: draft.occurredOn,
      endOn: _schedule.endOn,
    );
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final sync = ref.read(syncProvider.notifier);
    try {
      await ref.read(rulesRepositoryProvider).create(_ruleId, input);
    } on RuleFailure catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      if (mounted) setState(() => _saving = false);
      return;
    }
    // Brings down the rule and any transactions already due.
    await sync.syncNow();
    if (mounted) navigator.pop();
  }

  Future<void> _delete(Txn txn) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this transaction?'),
        content: txn.recurringRuleId == null
            ? null
            : const Text(
                'This one will not be created again. The recurring '
                'transaction keeps running.',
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
    await ref.read(localWriterProvider).deleteTransaction(txn.id);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _pickDate() async {
    final current = DateTime.parse(_date ?? _today);
    // The server takes a rule's start date at most a year back.
    final first = _repeating
        ? DateTime.parse(addDays(_today, -365))
        : DateTime(2000);
    final last = DateTime(DateTime.parse(_today).year + 1, 12, 31);
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: current.isBefore(first) ? current : first,
      lastDate: current.isAfter(last) ? current : last,
      currentDate: DateTime.parse(_today),
    );
    if (picked == null || !mounted) return;
    setState(
      () => _date = CalendarDate(
        picked.year,
        picked.month,
        picked.day,
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accounts = [
      for (final b
          in ref.watch(accountBalancesProvider).value ??
              const <AccountBalance>[])
        b.account,
    ];
    final categories =
        ref.watch(categoriesProvider).value ?? const <Category>[];
    final members =
        ref.watch(memberNamesProvider).value ?? const <String, Member>{};
    ref.watch(vaultTimezoneProvider);
    final me = ref.watch(sessionProvider).value?.memberId;
    final theme = Theme.of(context);
    final ruleId = _existing?.recurringRuleId;
    // Null once the rule has been deleted.
    final rule = ruleId == null
        ? null
        : ref
              .watch(recurringRulesProvider)
              .value
              ?.where((r) => r.id == ruleId)
              .firstOrNull;

    // Closed rows are hidden, except the ones this transaction already uses.
    final pickable = accounts
        .where(
          (a) =>
              !a.closed ||
              a.id == _existing?.accountId ||
              a.id == _existing?.toAccountId,
        )
        .toList();
    final kind = _type.categoryKind;
    final choices =
        categories
            .where(
              (c) =>
                  c.kind == kind &&
                  (!c.closed || c.id == _existing?.categoryId),
            )
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
    final isTransfer = _type == TransactionType.transfer;

    return Scaffold(
      appBar: AppBar(
        title: Text(_existing == null ? 'New transaction' : 'Edit transaction'),
        actions: [
          if (_existing != null)
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(_existing),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (ruleId != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                avatar: const Icon(Icons.repeat, size: 18),
                label: Text(
                  rule == null
                      ? 'Created by a recurring transaction'
                      : 'Repeats: ${describeSchedule(rule.freq, rule.intervalN, rule.dayOfMonth, rule.startOn)}',
                ),
                onPressed: rule == null
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => RuleFormScreen(rule: rule),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          SegmentedButton<TransactionType>(
            showSelectedIcon: false,
            segments: [
              for (final t in TransactionType.values)
                ButtonSegment(
                  value: t,
                  label: Text(t.label, maxLines: 1, softWrap: false),
                ),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() {
              // A category of the other kind can't carry over.
              if (s.first.categoryKind != _type.categoryKind) {
                _categoryId =
                    s.first.categoryKind == _existing?.type.categoryKind
                    ? _existing?.categoryId
                    : null;
              }
              _type = s.first;
              _errors = const {};
            }),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            autofocus: _existing == null,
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
          InkWell(
            onTap: _pickDate,
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: _repeating ? 'Start date' : 'Date',
                suffixIcon: const Icon(Icons.event),
              ),
              child: Text(
                _date == null || _date == _today
                    ? 'Today'
                    : DateFormat('EEE, d MMM yyyy')
                          .format(DateTime.parse(_date!)),
              ),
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
            options: pickable,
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
              options: pickable.where((a) => a.id != _accountId).toList(),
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
          if (_canRepeat) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.repeat),
              title: const Text('Repeat'),
              subtitle: _repeat
                  ? const Text(
                      'Needs a connection. Manage under More → Recurring.',
                    )
                  : null,
              value: _repeat,
              onChanged: _saving ? null : (v) => setState(() => _repeat = v),
            ),
          ],
          if (_repeating) ...[
            const SizedBox(height: 8),
            ScheduleFields(
              controller: _schedule,
              startOn: _date ?? _today,
              today: _today,
              preview: _schedule.preview(
                startOn: _date ?? _today,
                today: _today,
                from: _date ?? _today,
              ),
              showErrors: _scheduleChecked,
            ),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
