-- Bad rows are rejected, good rows are accepted.
begin;
set local search_path = public, extensions;
select no_plan();
\ir _fixtures.psql

-- Shorthands for the fixture ids.
\set va    '''a0000000-0000-4000-8000-000000000000'''
\set ma    '''a1000000-0000-4000-8000-000000000001'''
\set mb    '''b1000000-0000-4000-8000-000000000001'''
\set bank  '''a2000000-0000-4000-8000-000000000001'''
\set cash  '''a2000000-0000-4000-8000-000000000002'''
\set bankb '''b2000000-0000-4000-8000-000000000001'''
\set food  '''a3000000-0000-4000-8000-000000000001'''
\set sal   '''a3000000-0000-4000-8000-000000000002'''
\set foodb '''b3000000-0000-4000-8000-000000000001'''

-- psql does not interpolate variables inside quoted strings, so the statements
-- under test are built with format().
prepare tx(text, text, text, text, bigint) as
  insert into transactions
    (vault_id, account_id, to_account_id, type, amount_minor, category_id, occurred_on, created_by)
  values
    ('a0000000-0000-4000-8000-000000000000', $1::uuid, $2::uuid, $3::transaction_type, $5,
     $4::uuid, date '2026-01-15', 'a1000000-0000-4000-8000-000000000001');

-- Transactions: the valid shape of each type.
select lives_ok(format('execute tx(%L, null, ''expense'', %L, 100)', :bank, :food),
  'expense with an expense category');
select lives_ok(format('execute tx(%L, null, ''refund'', %L, 100)', :bank, :food),
  'refund with an expense category');
select lives_ok(format('execute tx(%L, null, ''income'', %L, 100)', :bank, :sal),
  'income with an income category');
select lives_ok(format('execute tx(%L, %L, ''transfer'', null, 100)', :bank, :cash),
  'transfer between two accounts');

-- Transactions: bad shapes.
select throws_like(format('execute tx(%L, null, ''expense'', %L, 0)', :bank, :food),
  '%transactions_amount_positive%', 'zero amount');
select throws_like(format('execute tx(%L, null, ''expense'', %L, -5)', :bank, :food),
  '%transactions_amount_positive%', 'negative amount');
select throws_like(format('execute tx(%L, null, ''transfer'', null, 100)', :bank),
  '%transactions_shape%', 'transfer without a destination');
select throws_like(format('execute tx(%L, %L, ''transfer'', null, 100)', :bank, :bank),
  '%transactions_shape%', 'transfer to the same account');
select throws_like(format('execute tx(%L, %L, ''transfer'', %L, 100)', :bank, :cash, :food),
  '%transactions_shape%', 'transfer with a category');
select throws_like(format('execute tx(%L, null, ''expense'', null, 100)', :bank),
  '%transactions_shape%', 'expense without a category');
select throws_like(format('execute tx(%L, null, ''income'', null, 100)', :bank),
  '%transactions_shape%', 'income without a category');
select throws_like(format('execute tx(%L, null, ''refund'', null, 100)', :bank),
  '%transactions_shape%', 'refund without a category');
select throws_like(format('execute tx(%L, %L, ''expense'', %L, 100)', :bank, :cash, :food),
  '%transactions_shape%', 'expense with a destination account');
select throws_like(format('execute tx(%L, null, ''expense'', %L, 100)', :bank, :sal),
  '%transactions_category_fk%', 'expense with an income category');
select throws_like(format('execute tx(%L, null, ''refund'', %L, 100)', :bank, :sal),
  '%transactions_category_fk%', 'refund with an income category');
select throws_like(format('execute tx(%L, null, ''income'', %L, 100)', :bank, :food),
  '%transactions_category_fk%', 'income with an expense category');

-- Transactions: cross-vault references.
select throws_like(format('execute tx(%L, null, ''expense'', %L, 100)', :bankb, :food),
  '%transactions_account_fk%', 'account from another vault');
select throws_like(format('execute tx(%L, %L, ''transfer'', null, 100)', :bank, :bankb),
  '%transactions_to_account_fk%', 'destination from another vault');
select throws_like(format('execute tx(%L, null, ''expense'', %L, 100)', :bank, :foodb),
  '%transactions_category_fk%', 'category from another vault');
select throws_like(
  format($f$insert into transactions (vault_id, account_id, type, amount_minor, category_id, occurred_on, created_by)
           values (%L, %L, 'expense', 100, %L, '2026-01-15', %L)$f$, :va, :bank, :food, :mb),
  '%transactions_created_by_fk%', 'created_by from another vault');
select throws_like(
  format('update categories set kind = ''income'' where id = %L', :food),
  '%transactions_category_fk%', 'kind of a category in use cannot change');

-- Recurring rules.
prepare rule(uuid, transaction_type, bigint, uuid, uuid, uuid, recurring_freq, int, int, date, date) as
  insert into recurring_rules
    (id, vault_id, type, amount_minor, account_id, to_account_id, category_id, freq,
     interval_n, day_of_month, start_on, end_on, next_run_on, created_by)
  values
    ($1, 'a0000000-0000-4000-8000-000000000000', $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $10,
     'a1000000-0000-4000-8000-000000000001');

select lives_ok(format(
  'execute rule(%L, ''expense'', 100, %L, null, %L, ''monthly'', 1, 31, ''2026-01-31'', null)',
  'a4000000-0000-4000-8000-000000000001', :bank, :food), 'monthly rule');
select lives_ok(format(
  'execute rule(%L, ''transfer'', 100, %L, %L, null, ''weekly'', 2, null, ''2026-01-01'', ''2026-12-31'')',
  'a4000000-0000-4000-8000-000000000002', :bank, :cash), 'bi-weekly transfer rule');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''expense'', 100, %L, null, %L, ''monthly'', 1, null, ''2026-01-01'', null)',
  :bank, :food), '%recurring_rules_day_of_month_monthly_only%', 'monthly rule without a day');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''expense'', 100, %L, null, %L, ''weekly'', 1, 5, ''2026-01-01'', null)',
  :bank, :food), '%recurring_rules_day_of_month_monthly_only%', 'weekly rule with a day of month');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''expense'', 100, %L, null, %L, ''monthly'', 1, 32, ''2026-01-01'', null)',
  :bank, :food), '%recurring_rules_day_of_month_range%', 'day 32');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''expense'', 100, %L, null, %L, ''daily'', 0, null, ''2026-01-01'', null)',
  :bank, :food), '%recurring_rules_interval_positive%', 'zero interval');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''expense'', 100, %L, null, %L, ''daily'', 1, null, ''2026-02-01'', ''2026-01-01'')',
  :bank, :food), '%recurring_rules_end_after_start%', 'end before start');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''expense'', 0, %L, null, %L, ''daily'', 1, null, ''2026-01-01'', null)',
  :bank, :food), '%recurring_rules_amount_positive%', 'rule with zero amount');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''transfer'', 100, %L, null, null, ''daily'', 1, null, ''2026-01-01'', null)',
  :bank), '%recurring_rules_shape%', 'transfer rule without a destination');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''expense'', 100, %L, null, %L, ''daily'', 1, null, ''2026-01-01'', null)',
  :bank, :sal), '%recurring_rules_category_fk%', 'expense rule with an income category');
select throws_like(format(
  'execute rule(gen_random_uuid(), ''expense'', 100, %L, null, %L, ''daily'', 1, null, ''2026-01-01'', null)',
  :bankb, :food), '%recurring_rules_account_fk%', 'rule using another vault''s account');

-- One transaction per rule occurrence, even after a soft delete.
prepare occurrence(uuid, date) as
  insert into transactions
    (vault_id, account_id, type, amount_minor, category_id, occurred_on, created_by,
     recurring_rule_id, occurrence_date)
  values
    ('a0000000-0000-4000-8000-000000000000', 'a2000000-0000-4000-8000-000000000001', 'expense', 100,
     'a3000000-0000-4000-8000-000000000001', coalesce($2, date '2026-01-31'),
     'a1000000-0000-4000-8000-000000000001', $1, $2);

select lives_ok($$execute occurrence('a4000000-0000-4000-8000-000000000001', '2026-01-31')$$,
  'first occurrence');
update transactions set deleted_at = now() where occurrence_date = '2026-01-31';
select throws_like($$execute occurrence('a4000000-0000-4000-8000-000000000001', '2026-01-31')$$,
  '%transactions_occurrence_key%', 'duplicate of a deleted occurrence');
select throws_like($$execute occurrence('a4000000-0000-4000-8000-000000000001', null)$$,
  '%transactions_occurrence_pair%', 'rule id without an occurrence date');
select throws_like($$execute occurrence(null, '2026-02-28')$$,
  '%transactions_occurrence_pair%', 'occurrence date without a rule id');

-- Budgets.
prepare budget(uuid, bigint) as
  insert into budgets (vault_id, category_id, monthly_limit_minor)
  values ('a0000000-0000-4000-8000-000000000000', $1, $2);

select throws_like(format('execute budget(%L, 0)', :food),
  '%budgets_limit_positive%', 'zero budget');
select throws_like(format('execute budget(%L, 100)', :sal),
  '%budgets_category_fk%', 'budget on an income category');
select throws_like(format('execute budget(%L, 100)', :foodb),
  '%budgets_category_fk%', 'budget on another vault''s category');
select lives_ok(format('execute budget(%L, 100)', :food), 'budget on an expense category');
select throws_like(format('execute budget(%L, 200)', :food),
  '%budgets_one_live_per_category%', 'second live budget for a category');
update budgets set deleted_at = now() where category_id = :food;
select lives_ok(format('execute budget(%L, 200)', :food), 'new budget after deleting the old one');

-- Accounts and categories.
prepare account(uuid, account_type, bigint, bigint, text) as
  insert into accounts (vault_id, owner_member_id, type, opening_balance_minor, credit_limit_minor, name)
  values ('a0000000-0000-4000-8000-000000000000', $1, $2, $3, $4, $5);

select lives_ok(format('execute account(%L, ''credit_card'', 0, 5000000, ''Card'')', :ma),
  'credit card with a limit');
select throws_like(format('execute account(%L, ''bank'', 0, 100, ''x'')', :ma),
  '%accounts_credit_limit_cards_only%', 'credit limit on a bank account');
select throws_like(format('execute account(%L, ''credit_card'', 0, 0, ''x'')', :ma),
  '%accounts_credit_limit_positive%', 'zero credit limit');
select throws_like(format('execute account(%L, ''bank'', -1, null, ''x'')', :ma),
  '%accounts_opening_balance_not_negative%', 'negative opening balance');
select throws_like(format('execute account(%L, ''bank'', 0, null, ''  '')', :ma),
  '%accounts_name_not_blank%', 'blank account name');
select throws_like(format('execute account(%L, ''bank'', 0, null, ''x'')', :mb),
  '%accounts_owner_fk%', 'owner from another vault');
select throws_ok(format('execute account(%L, ''wallet'', 0, null, ''x'')', :ma),
  '22P02', null, 'unknown account type');
select throws_like(
  format($f$insert into categories (vault_id, name, kind, icon, color)
           values (%L, 'x', 'expense', 'x', 'red')$f$, :va),
  '%categories_color_hex%', 'colour that is not #RRGGBB');

-- Vaults, members, invite codes.
select throws_like($$insert into vaults (name, currency) values ('x', 'USD')$$,
  '%vaults_currency_inr%', 'non-INR vault');
select throws_like($$insert into vaults (name, timezone) values ('x', 'Mars/Olympus')$$,
  '%unknown timezone%', 'unknown timezone');
select throws_like(
  format($f$insert into members (vault_id, auth_uid, display_name)
           values (%L, 'b9000000-0000-4000-8000-000000000001', 'x')$f$, :va),
  '%members_auth_uid_key%', 'one device cannot be two members');
select throws_like(
  format($f$insert into invite_codes (code_hash, vault_id, kind, expires_at)
           values ('h1', %L, 'relink', now())$f$, :va),
  '%invite_codes_member_matches_kind%', 'relink code without a member');
select throws_like(
  format($f$insert into invite_codes (code_hash, vault_id, kind, member_id, expires_at)
           values ('h2', %L, 'join', %L, now())$f$, :va, :ma),
  '%invite_codes_member_matches_kind%', 'join code with a member');
select throws_like(
  format($f$insert into invite_codes (code_hash, vault_id, kind, member_id, expires_at)
           values ('h3', %L, 'relink', %L, now())$f$, :va, :mb),
  '%invite_codes_member_fk%', 'relink code for another vault''s member');

select * from finish();
rollback;
