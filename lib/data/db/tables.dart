// ignore_for_file: recursive_getters (Drift's `check(col...)` idiom refers to the column being defined)

import 'package:drift/drift.dart';

import 'enums.dart';

// Mirrors the Postgres tables (supabase/migrations). Column names are the
// snake_case Postgres names so a row's columns double as its push payload.
// Foreign keys are not declared: pulls can bring children before parents.
// Dates (`occurred_on` etc.) are `yyyy-MM-dd` text, like Postgres `date`.
// `category_kind` is server-generated and does not exist locally.

// ---- Pulled, read-only ----

@DataClassName('Vault')
class Vaults extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get currency => text().withDefault(const Constant('INR'))();
  TextColumn get timezone =>
      text().withDefault(const Constant('Asia/Kolkata'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('Member')
class Members extends Table {
  TextColumn get id => text()();
  TextColumn get vaultId => text()();
  TextColumn get displayName => text()();
  TextColumn get role => text().map(memberRoleConverter)();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('RecurringRule')
class RecurringRules extends Table {
  TextColumn get id => text()();
  TextColumn get vaultId => text()();
  TextColumn get type => text().map(transactionTypeConverter)();
  IntColumn get amountMinor => integer()();
  TextColumn get accountId => text()();
  TextColumn get toAccountId => text().nullable()();
  TextColumn get categoryId => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get createdBy => text()();
  TextColumn get freq => text().map(recurringFreqConverter)();
  IntColumn get intervalN => integer().withDefault(const Constant(1))();
  IntColumn get dayOfMonth => integer().nullable()();
  TextColumn get startOn => text()();
  TextColumn get endOn => text().nullable()();
  TextColumn get nextRunOn => text()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

// ---- Two-way synced ----

@DataClassName('Account')
class Accounts extends Table {
  TextColumn get id => text()();
  TextColumn get vaultId => text()();
  TextColumn get ownerMemberId => text()();
  TextColumn get name => text()();
  TextColumn get type => text().map(accountTypeConverter)();
  IntColumn get openingBalanceMinor =>
      integer().withDefault(const Constant(0))();
  IntColumn get creditLimitMinor => integer().nullable()();
  BoolColumn get closed => boolean().withDefault(const Constant(false))();

  /// Whether it counts towards its owner's balance on Home.
  BoolColumn get inBalance => boolean().withDefault(const Constant(true))();

  /// Whether it counts towards the joint savings total.
  BoolColumn get inSavings => boolean().withDefault(const Constant(true))();
  DateTimeColumn get clientModifiedAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('Category')
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get vaultId => text()();
  TextColumn get name => text()();
  TextColumn get kind => text().map(categoryKindConverter)();
  TextColumn get icon => text()();
  TextColumn get color => text()();
  BoolColumn get closed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get clientModifiedAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('Txn')
@TableIndex(name: 'transactions_account_idx', columns: {#accountId})
@TableIndex(name: 'transactions_to_account_idx', columns: {#toAccountId})
@TableIndex(name: 'transactions_category_idx', columns: {#categoryId})
@TableIndex(name: 'transactions_occurred_idx', columns: {#occurredOn})
class Transactions extends Table {
  TextColumn get id => text()();
  TextColumn get vaultId => text()();
  TextColumn get accountId => text()();
  TextColumn get toAccountId => text().nullable()();
  TextColumn get type => text().map(transactionTypeConverter)();
  IntColumn get amountMinor =>
      integer().check(amountMinor.isBiggerThanValue(0))();
  TextColumn get categoryId => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get occurredOn => text()();
  TextColumn get createdBy => text()();
  TextColumn get recurringRuleId => text().nullable()();
  TextColumn get occurrenceDate => text().nullable()();
  DateTimeColumn get clientModifiedAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('Budget')
class Budgets extends Table {
  TextColumn get id => text()();
  TextColumn get vaultId => text()();
  TextColumn get categoryId => text()();
  IntColumn get monthlyLimitMinor =>
      integer().check(monthlyLimitMinor.isBiggerThanValue(0))();
  DateTimeColumn get clientModifiedAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

// ---- Local only ----

/// Budget alerts this device has already shown.
@DataClassName('SentBudgetAlert')
class BudgetAlerts extends Table {
  TextColumn get categoryId => text()();

  /// `yyyy-MM`.
  TextColumn get month => text()();
  IntColumn get threshold => integer()();

  @override
  Set<Column<Object>> get primaryKey => {categoryId, month, threshold};
}

// ---- Sync bookkeeping (local only) ----

/// Pending pushes. `id` autoincrements, so ordering by it is FIFO.
@DataClassName('OutboxEntry')
class Outbox extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get targetTable => text()();
  TextColumn get rowId => text()();

  /// The full row as JSON (wire format). Upserts must send the whole row.
  TextColumn get payload => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();

  /// Set when the server refused the write. Parked entries are skipped.
  DateTimeColumn get parkedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

/// One pull cursor per pulled table.
@DataClassName('SyncCursor')
class SyncState extends Table {
  TextColumn get targetTable => text()();

  /// Greatest `updated_at` seen. Null until the first pull.
  DateTimeColumn get cursor => dateTime().nullable()();
  DateTimeColumn get lastPulledAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {targetTable};
}
