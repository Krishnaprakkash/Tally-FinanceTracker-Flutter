import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/auth_repository.dart';
import '../auth/session_provider.dart';
import '../common/tap_card.dart';
import 'members_repository.dart';

class MembersScreen extends ConsumerWidget {
  const MembersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(sessionProvider).value;
    final isAdmin = me?.isAdmin ?? false;
    final members = ref.watch(membersProvider);
    final pending = isAdmin ? ref.watch(pendingCodesProvider) : null;

    // Waits for the reload so the pull-to-refresh spinner stays up. A failure
    // shows in the list itself.
    Future<void> refresh() async {
      ref.invalidate(pendingCodesProvider);
      try {
        ref.invalidate(membersProvider);
        await ref.read(membersProvider.future);
      } on Object {
        return;
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Members')),
      floatingActionButton: isAdmin
          ? FloatingActionButton.extended(
              onPressed: () => _run(context, ref, () async {
                final c = await ref
                    .read(membersRepositoryProvider)
                    .createInvite();
                ref.invalidate(pendingCodesProvider);
                if (context.mounted) {
                  await _showCode(context, 'Invite code', c);
                }
              }),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Invite'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: refresh,
        child: members.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(friendlyMemberError(e)),
              ),
              Center(
                child: OutlinedButton(
                  onPressed: refresh,
                  child: const Text('Retry'),
                ),
              ),
            ],
          ),
          data: (list) => ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              for (final m in list)
                _MemberTile(
                  member: m,
                  isMe: m.id == me?.memberId,
                  isAdmin: isAdmin,
                ),
              if (pending != null)
                ..._pendingSection(context, ref, pending, list),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _pendingSection(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<PendingCode>> pending,
    List<MemberRow> members,
  ) {
    if (pending.hasError) {
      return const [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 24, 16, 4),
          child: Text("Couldn't load open codes. Pull down to retry."),
        ),
      ];
    }
    final codes = pending.value ?? const <PendingCode>[];
    if (codes.isEmpty) return const [];
    final fmt = DateFormat('d MMM, h:mm a');
    String nameOf(String? id) => members
        .firstWhere(
          (m) => m.id == id,
          orElse: () => const MemberRow(
            id: '',
            displayName: '?',
            role: MemberRole.member,
            active: false,
          ),
        )
        .displayName;
    return [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 24, 16, 4),
        child: Text('Open codes'),
      ),
      for (final c in codes)
        TapCard(
          child: ListTile(
            leading: Icon(c.kind == 'join' ? Icons.person_add_alt : Icons.link),
            title: Text(
              c.kind == 'join'
                  ? 'Invite code'
                  : 'Re-link code for ${nameOf(c.memberId)}',
            ),
            subtitle: Text('Expires ${fmt.format(c.expiresAt)}'),
            trailing: IconButton(
              tooltip: 'Revoke',
              icon: const Icon(Icons.cancel_outlined),
              onPressed: () => _run(context, ref, () async {
                await ref
                    .read(membersRepositoryProvider)
                    .revokeCode(c.codeHash);
                ref.invalidate(pendingCodesProvider);
              }),
            ),
          ),
        ),
    ];
  }
}

class _MemberTile extends ConsumerWidget {
  const _MemberTile({
    required this.member,
    required this.isMe,
    required this.isAdmin,
  });
  final MemberRow member;
  final bool isMe;
  final bool isAdmin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final repo = ref.read(membersRepositoryProvider);
    final isAdminRole = member.role == MemberRole.admin;
    final canAct = isAdmin && member.active;

    Future<void> afterChange() async {
      ref.invalidate(membersProvider);
      ref.invalidate(pendingCodesProvider);
      if (isMe) ref.invalidate(sessionProvider);
    }

    return TapCard(
      child: ListTile(
        enabled: member.active,
        leading: CircleAvatar(
          child: Text(member.displayName.characters.first.toUpperCase()),
        ),
        title: Text(isMe ? '${member.displayName} (you)' : member.displayName),
        subtitle: Text(isAdminRole ? 'Admin' : 'Member'),
        trailing: !member.active
            ? Chip(
                label: const Text('Inactive'),
                backgroundColor: scheme.surfaceContainerHighest,
              )
            : canAct
            ? PopupMenuButton<String>(
                onSelected: (v) => _run(context, ref, () async {
                  switch (v) {
                    case 'role':
                      await repo.setRole(
                        member.id,
                        isAdminRole ? MemberRole.member : MemberRole.admin,
                      );
                    case 'relink':
                      final c = await repo.createRelinkCode(member.id);
                      if (context.mounted) {
                        await _showCode(
                          context,
                          'Re-link code for ${member.displayName}',
                          c,
                        );
                      }
                    case 'remove':
                      final ok = await _confirm(
                        context,
                        'Remove ${member.displayName}?',
                        'Their phone loses access. Their past entries stay.',
                      );
                      if (!ok) return;
                      await repo.removeMember(member.id);
                  }
                  await afterChange();
                }),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'role',
                    child: Text(isAdminRole ? 'Make member' : 'Make admin'),
                  ),
                  if (!isMe)
                    const PopupMenuItem(
                      value: 'relink',
                      child: Text('Re-link code'),
                    ),
                  if (!isMe)
                    const PopupMenuItem(value: 'remove', child: Text('Remove')),
                ],
              )
            : null,
      ),
    );
  }
}

Future<void> _run(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function() action,
) async {
  try {
    await action();
  } on Object catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyMemberError(e))));
    }
  }
}

Future<bool> _confirm(BuildContext context, String title, String body) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

Future<void> _showCode(BuildContext context, String title, IssuedCode c) {
  final fmt = DateFormat('d MMM, h:mm a');
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            c.code,
            style: Theme.of(ctx).textTheme.headlineMedium
                ?.copyWith(letterSpacing: 2),
          ),
          const SizedBox(height: 12),
          Text('Shown once. Works once. Expires ${fmt.format(c.expiresAt)}.'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: c.code));
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx)
                  .showSnackBar(const SnackBar(content: Text('Copied')));
            }
          },
          child: const Text('Copy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}
