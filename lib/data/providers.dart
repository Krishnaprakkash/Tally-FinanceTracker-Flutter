import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/vault_time.dart';
import 'db/app_database.dart';
import 'local_writer.dart';
import 'removal.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.open();
  ref.onDispose(db.close);
  return db;
});

final localWriterProvider = Provider<LocalWriter>(
  (ref) => LocalWriter(ref.watch(databaseProvider)),
);

final removerProvider = Provider<Remover>(
  (ref) => Remover(ref.watch(databaseProvider), ref.watch(localWriterProvider)),
);

// ---- Live local reads ----

/// Live accounts with balances, closed ones included.
final accountBalancesProvider = StreamProvider<List<AccountBalance>>(
  (ref) => ref.watch(databaseProvider).watchAccountBalances(),
);

/// Live categories, closed ones included.
final categoriesProvider = StreamProvider<List<Category>>(
  (ref) => ref.watch(databaseProvider).watchCategories(),
);

/// Live transactions, newest first.
final transactionsProvider = StreamProvider<List<Txn>>(
  (ref) => ref.watch(databaseProvider).watchTransactions(),
);

/// Live recurring rules as last pulled, paused and ended ones included.
final recurringRulesProvider = StreamProvider<List<RecurringRule>>(
  (ref) => ref.watch(databaseProvider).watchRecurringRules(),
);

/// The vault's timezone as last pulled. It decides what "today" is.
final vaultTimezoneProvider = StreamProvider<String>((ref) {
  final db = ref.watch(databaseProvider);
  return db
      .select(db.vaults)
      .watch()
      .map((rows) => rows.firstOrNull?.timezone ?? defaultVaultTimezone);
});

/// Members as last pulled, inactive ones included, by id. For names; the member
/// management screen reads the server directly.
final memberNamesProvider = StreamProvider<Map<String, Member>>((ref) {
  final db = ref.watch(databaseProvider);
  return db
      .select(db.members)
      .watch()
      .map((rows) => {for (final m in rows) m.id: m});
});
