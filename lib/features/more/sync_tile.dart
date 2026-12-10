import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/sync/sync_providers.dart';

/// Sync state. Tap to sync now, which also retries rejected changes.
class SyncTile extends ConsumerWidget {
  const SyncTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncProvider);
    final last = s.lastSyncedAt;
    final lines = [
      if (s.syncing)
        'Syncing…'
      else if (!s.online)
        "Can't reach the server"
      else if (last != null)
        'Last synced ${DateFormat('d MMM, h:mm a').format(last.toLocal())}'
      else
        'Not synced yet',
      if (s.pending > 0) '${s.pending} waiting to upload',
      if (s.rejected > 0) '${s.rejected} rejected: ${s.rejectedError ?? 'unknown error'}',
      ?s.notice,
    ];
    return ListTile(
      leading: Icon(
        s.rejected > 0
            ? Icons.sync_problem
            : s.online
                ? Icons.sync
                : Icons.cloud_off_outlined,
      ),
      title: const Text('Sync'),
      subtitle: Text(lines.join('\n')),
      onTap: () => ref.read(syncProvider.notifier).retryRejected(),
    );
  }
}
