import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/vault_time.dart';
import '../../data/providers.dart';
import '../../data/sync/sync_providers.dart';
import 'vault_export.dart';

/// The admin's backup: reads the whole vault from the server and hands the two
/// files to the share sheet.
class ExportTile extends ConsumerStatefulWidget {
  const ExportTile({super.key});

  @override
  ConsumerState<ExportTile> createState() => _ExportTileState();
}

class _ExportTileState extends ConsumerState<ExportTile> {
  bool _busy = false;

  Future<void> _export() async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String message) =>
        messenger.showSnackBar(SnackBar(content: Text(message)));

    setState(() => _busy = true);
    try {
      // Anything entered on this phone should be in the backup.
      await ref.read(syncProvider.notifier).syncNow();
      if (!mounted) return;
      final db = ref.read(databaseProvider);
      final queued = await db.select(db.outbox).get();
      if (queued.any((e) => e.parkedAt == null)) {
        say(
          "This phone has changes that haven't synced yet. "
          'Check your connection and try again.',
        );
        return;
      }

      final data = await fetchVaultData(ref.read(syncRemoteProvider));
      if (!mounted) return;
      final timezone =
          ref.read(vaultTimezoneProvider).value ?? defaultVaultTimezone;
      final date = vaultToday(timezone).toString();
      final dir = await getTemporaryDirectory();
      Future<XFile> write(String name, String content, String mimeType) async {
        final file = await File(p.join(dir.path, name)).writeAsString(content);
        return XFile(file.path, mimeType: mimeType);
      }

      final files = [
        await write(
          'finance-backup-$date.json',
          backupJson(data, exportedAt: DateTime.now()),
          'application/json',
        ),
        await write(
          'finance-transactions-$date.csv',
          transactionsCsv(data),
          'text/csv',
        ),
      ];
      if (queued.isNotEmpty) {
        say('Changes the server refused are not in the export. See Sync.');
      }
      await SharePlus.instance.share(ShareParams(files: files));
    } on Object catch (e) {
      say('Export failed. It needs an internet connection. ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.ios_share),
    title: const Text('Export data'),
    subtitle: const Text('Full backup and a transactions spreadsheet'),
    trailing: _busy
        ? const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : null,
    onTap: _busy ? null : _export,
  );
}
