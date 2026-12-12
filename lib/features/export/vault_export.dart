import 'dart:convert';

import '../../data/sync/sync_engine.dart';
import '../../data/sync/sync_remote.dart';

/// Version of the backup file. `supabase/restore` reads it.
const backupFormat = 1;

/// Every row of the vault as the server holds it, deleted ones included, keyed
/// by table name. Invite codes are left out: they expire within a day.
typedef VaultData = Map<String, List<WireRow>>;

Future<VaultData> fetchVaultData(
  SyncRemote remote, {
  int pageSize = 500,
}) async {
  final data = <String, List<WireRow>>{};
  for (final table in pulledTables) {
    final rows = <WireRow>[];
    PageKey? after;
    while (true) {
      final page = await remote.fetchPage(table, after: after, limit: pageSize);
      rows.addAll(page);
      if (page.length < pageSize) break;
      after = (
        updatedAt: page.last['updated_at'] as String,
        id: page.last['id'] as String,
      );
    }
    data[table] = rows;
  }
  return data;
}

String backupJson(VaultData data, {required DateTime exportedAt}) =>
    jsonEncode({
      'format': backupFormat,
      'exported_at': exportedAt.toUtc().toIso8601String(),
      ...data,
    });

/// Live transactions for a spreadsheet, oldest first, with names instead of ids.
/// Amounts are plain rupees (`1234.50`) so they add up; the type says which way
/// the money went. Starts with a byte order mark so Excel reads it as UTF-8.
String transactionsCsv(VaultData data) {
  Map<Object?, WireRow> byId(String table) => {
    for (final r in data[table]!) r['id']: r,
  };
  final accounts = byId('accounts');
  final categories = byId('categories');
  final members = byId('members');

  final live =
      [
        for (final t in data['transactions']!)
          if (t['deleted_at'] == null) t,
      ]..sort(
        (a, b) =>
            (a['occurred_on'] as String).compareTo(b['occurred_on'] as String),
      );

  final out = StringBuffer('﻿');
  void line(List<Object?> cells) =>
      out.write('${cells.map(_cell).join(',')}\r\n');

  line([
    'Date', 'Type', 'Amount (INR)', 'Account', 'To account', 'Category',
    'Member', 'Note', 'Entered by', //
  ]);
  for (final t in live) {
    final account = accounts[t['account_id']];
    line([
      t['occurred_on'],
      t['type'],
      _rupees((t['amount_minor'] as num).toInt()),
      account?['name'],
      accounts[t['to_account_id']]?['name'],
      categories[t['category_id']]?['name'],
      members[account?['owner_member_id']]?['display_name'],
      t['note'],
      members[t['created_by']]?['display_name'],
    ]);
  }
  return out.toString();
}

String _rupees(int paise) =>
    '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';

String _cell(Object? value) {
  var s = value?.toString() ?? '';
  // A spreadsheet would run text starting like this as a formula.
  if (s.startsWith(RegExp(r'[=+\-@\t\r]'))) s = "'$s";
  return s.contains(RegExp('[",\r\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
}
