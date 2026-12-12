import 'package:finance_tracker/data/sync/sync_remote.dart';
import 'package:finance_tracker/features/export/vault_export.dart';
import 'package:flutter_test/flutter_test.dart';

/// Serves [tables] in pages, in the order given.
class _Remote implements SyncRemote {
  _Remote(this.tables);
  final Map<String, List<WireRow>> tables;

  @override
  Future<List<WireRow>> fetchPage(
    String table, {
    DateTime? since,
    PageKey? after,
    required int limit,
  }) async {
    final rows = tables[table] ?? const <WireRow>[];
    final from = after == null
        ? 0
        : rows.indexWhere((r) => r['id'] == after.id) + 1;
    return rows.skip(from).take(limit).toList();
  }

  @override
  Future<WireRow?> fetchRow(String table, String id) =>
      throw UnimplementedError();

  @override
  Future<WireRow?> upsert(String table, Map<String, dynamic> row) =>
      throw UnimplementedError();
}

void main() {
  WireRow txn(
    String id,
    int amount,
    String date, {
    String? note,
    String? deletedAt,
  }) => {
    'id': id,
    'updated_at': '2026-12-01T00:00:00Z',
    'account_id': 'bank',
    'to_account_id': null,
    'category_id': 'food',
    'type': 'expense',
    'amount_minor': amount,
    'occurred_on': date,
    'created_by': 'asha',
    'note': note,
    'deleted_at': deletedAt,
  };

  test('every row of every table is fetched, across pages', () async {
    final data = await fetchVaultData(
      _Remote({
        'transactions': [
          for (var i = 0; i < 5; i++) txn('t$i', 100, '2026-12-01'),
        ],
      }),
      pageSize: 2,
    );
    expect(data['transactions'], hasLength(5));
    expect(data.keys, containsAll(['vaults', 'members', 'budgets']));
  });

  test('the CSV has exact rupees, names, escaping and no deleted rows', () {
    final csv = transactionsCsv({
      'accounts': [
        {'id': 'bank', 'name': 'HDFC, joint', 'owner_member_id': 'ravi'},
      ],
      'categories': [
        {'id': 'food', 'name': 'Food'},
      ],
      'members': [
        {'id': 'asha', 'display_name': 'Asha'},
        {'id': 'ravi', 'display_name': 'Ravi'},
      ],
      'transactions': [
        txn('b', 12345605, '2026-12-02', note: '=1+1'),
        txn('a', 7, '2026-12-01', note: 'a "treat"\nfor two'),
        txn('c', 100, '2026-12-03', deletedAt: '2026-12-03T00:00:00Z'),
      ],
    });

    expect(
      csv,
      '﻿Date,Type,Amount (INR),Account,To account,Category,Member,Note,'
      'Entered by\r\n'
      '2026-12-01,expense,0.07,"HDFC, joint",,Food,Ravi,"a ""treat""\nfor two",'
      'Asha\r\n'
      "2026-12-02,expense,123456.05,\"HDFC, joint\",,Food,Ravi,'=1+1,Asha\r\n",
    );
  });
}
