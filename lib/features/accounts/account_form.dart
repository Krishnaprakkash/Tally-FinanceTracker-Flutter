import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ids.dart';
import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../auth/session_provider.dart';
import '../common/remove_action.dart';
import 'account_type_ui.dart';

/// Add an account, or edit [account]. The type is fixed once created, because
/// it decides what the balance means.
class AccountFormScreen extends ConsumerStatefulWidget {
  const AccountFormScreen({super.key, this.account});
  final Account? account;

  @override
  ConsumerState<AccountFormScreen> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.account?.name);
  // The opening balance, new accounts only.
  final _balance = TextEditingController();
  late final _limit = TextEditingController(
    text: _text(widget.account?.creditLimitMinor),
  );
  late AccountType _type = widget.account?.type ?? AccountType.bank;
  late String? _owner =
      widget.account?.ownerMemberId ??
      ref.read(sessionProvider).value?.memberId;
  bool _saving = false;

  // Blank for zero; formatPaise keeps a leading minus.
  static String _text(int? paise) =>
      paise == null || paise == 0 ? '' : formatPaise(paise, symbol: false);

  @override
  void dispose() {
    _name.dispose();
    _balance.dispose();
    _limit.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final me = ref.read(sessionProvider).value;
    if (me == null) return;
    setState(() => _saving = true);
    try {
      final now = DateTime.now().toUtc();
      // The balance is only set when the account is created; after that
      // transactions move it.
      final opening = widget.account?.openingBalanceMinor ??
          parseSignedBalanceToPaise(_balance.text)!;
      final base =
          widget.account ??
          Account(
            id: newId(),
            vaultId: me.vaultId,
            ownerMemberId: _owner!,
            name: '',
            type: _type,
            openingBalanceMinor: 0,
            closed: false,
            inBalance: true,
            inSavings: true,
            clientModifiedAt: now,
            updatedAt: now,
          );
      await ref
          .read(localWriterProvider)
          .saveAccount(
            base.copyWith(
              name: _name.text.trim(),
              ownerMemberId: _owner,
              openingBalanceMinor: opening,
              creditLimitMinor: Value(
                _type == AccountType.creditCard
                    ? parseAmountToPaise(_limit.text)
                    : null,
              ),
            ),
          );
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Couldn't save: $e")));
    }
  }

  Future<void> _remove(Account account) async {
    final removed = await confirmAndRemove(
      context,
      ref,
      name: account.name,
      remove: () => ref.read(removerProvider).removeAccount(account.id),
    );
    if (removed && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.account;
    final members =
        ref.watch(memberNamesProvider).value ?? const <String, Member>{};
    // Active members, plus the current owner even if since removed.
    final owners =
        members.values
            .where((m) => m.active || m.id == existing?.ownerMemberId)
            .toList()
          ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final isCard = _type == AccountType.creditCard;
    final currentBalance = existing == null
        ? null
        : ref
              .watch(accountBalancesProvider)
              .value
              ?.where((b) => b.account.id == existing.id)
              .firstOrNull
              ?.balanceMinor;
    const amountKeyboard = TextInputType.numberWithOptions(decimal: true);

    return Scaffold(
      appBar: AppBar(
        title: Text(existing == null ? 'New account' : 'Edit account'),
        actions: [
          if (existing != null)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _remove(existing),
            ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
              textCapitalization: TextCapitalization.words,
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Enter a name' : null,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<AccountType>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [
                for (final t in AccountType.values)
                  DropdownMenuItem(value: t, child: Text(t.label)),
              ],
              onChanged: existing == null
                  ? (t) => setState(() => _type = t!)
                  : null,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              // The members list may arrive after the first build.
              key: ValueKey(owners.length),
              initialValue: owners.any((m) => m.id == _owner) ? _owner : null,
              decoration: const InputDecoration(labelText: 'Owner'),
              items: [
                for (final m in owners)
                  DropdownMenuItem(
                    value: m.id,
                    child: Text(
                      m.active ? m.displayName : '${m.displayName} (inactive)',
                    ),
                  ),
              ],
              onChanged: (id) => _owner = id,
              validator: (_) => _owner == null ? 'Pick an owner' : null,
            ),
            const SizedBox(height: 16),
            if (existing == null)
              TextFormField(
                controller: _balance,
                decoration: InputDecoration(
                  labelText: isCard ? 'Opening amount owed' : 'Opening balance',
                  prefixText: '₹ ',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                validator: (v) => parseSignedBalanceToPaise(v ?? '') == null
                    ? 'Enter an amount'
                    : null,
              )
            else
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isCard ? 'Amount owed' : 'Balance'),
                subtitle: const Text('Changes only through transactions'),
                trailing: Text(
                  formatPaise(currentBalance ?? 0),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            if (isCard) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _limit,
                decoration: const InputDecoration(
                  labelText: 'Credit limit (optional)',
                  prefixText: '₹ ',
                ),
                keyboardType: amountKeyboard,
                validator: (v) =>
                    (v ?? '').trim().isEmpty || parseAmountToPaise(v!) != null
                    ? null
                    : 'Enter an amount above zero',
              ),
            ],
            const SizedBox(height: 8),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
