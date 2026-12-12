-- A backup restores to the same rows. The fixture vault is exported as the app
-- would, deleted, and brought back with the SQL that restore.sql runs.
begin;
set local search_path = public, extensions;
select no_plan();
\ir _fixtures.psql

\set vault '''a0000000-0000-4000-8000-000000000000'''
\set me '''a1000000-0000-4000-8000-000000000001'''
\set bank '''a2000000-0000-4000-8000-000000000001'''
\set cash '''a2000000-0000-4000-8000-000000000002'''
\set food '''a3000000-0000-4000-8000-000000000001'''
\set rule '''a7000000-0000-4000-8000-000000000001'''

-- One of each awkward row: a rule and its occurrence, a transfer, a deleted
-- transaction, a closed account, non-ASCII text, a budget.
insert into recurring_rules (
  id, vault_id, type, amount_minor, account_id, category_id, created_by, freq,
  day_of_month, start_on, next_run_on)
values (:rule, :vault, 'expense', 500, :bank, :food, :me, 'monthly', 31,
  '2026-01-31', '2026-02-28');
insert into transactions (
  vault_id, account_id, type, amount_minor, category_id, note, occurred_on,
  created_by, recurring_rule_id, occurrence_date)
values (:vault, :bank, 'expense', 500, :food, E'चाय "and"\n\\ snacks', '2026-01-31',
  :me, :rule, '2026-01-31');
insert into transactions (
  vault_id, account_id, to_account_id, type, amount_minor, occurred_on, created_by)
values (:vault, :bank, :cash, 'transfer', 9007199254740993, '2026-02-01', :me);
insert into transactions (
  vault_id, account_id, type, amount_minor, category_id, occurred_on, created_by,
  deleted_at)
values (:vault, :bank, 'refund', 100, :food, '2026-02-02', :me, now());
update accounts set closed = true, in_balance = false where id = :cash;
update accounts set in_savings = false where id = :bank;
insert into budgets (vault_id, category_id, monthly_limit_minor)
values (:vault, :food, 100000);

create temp view vault_rows as
  select 'vaults' as t, to_jsonb(x) - 'updated_at' as r from vaults x where id = :vault
  union all select 'members', to_jsonb(x) - 'updated_at' from members x where vault_id = :vault
  union all select 'accounts', to_jsonb(x) - 'updated_at' from accounts x where vault_id = :vault
  union all select 'categories', to_jsonb(x) - 'updated_at' from categories x where vault_id = :vault
  union all select 'recurring_rules', to_jsonb(x) - 'updated_at' from recurring_rules x where vault_id = :vault
  union all select 'transactions', to_jsonb(x) - 'updated_at' from transactions x where vault_id = :vault
  union all select 'budgets', to_jsonb(x) - 'updated_at' from budgets x where vault_id = :vault;
create temp table before_rows as select * from vault_rows;

select jsonb_build_object(
  'format', 1,
  'vaults', (select jsonb_agg(to_jsonb(x)) from vaults x where id = :vault),
  'members', (select jsonb_agg(to_jsonb(x)) from members x where vault_id = :vault),
  'accounts', (select jsonb_agg(to_jsonb(x)) from accounts x where vault_id = :vault),
  'categories', (select jsonb_agg(to_jsonb(x)) from categories x where vault_id = :vault),
  'recurring_rules', (select jsonb_agg(to_jsonb(x)) from recurring_rules x where vault_id = :vault),
  'transactions', (select jsonb_agg(to_jsonb(x)) from transactions x where vault_id = :vault),
  'budgets', (select jsonb_agg(to_jsonb(x)) from budgets x where vault_id = :vault)
)::text as backup \gset

delete from budgets where vault_id = :vault;
delete from transactions where vault_id = :vault;
delete from recurring_rules where vault_id = :vault;
delete from categories where vault_id = :vault;
delete from accounts where vault_id = :vault;
delete from members where vault_id = :vault;
delete from vaults where id = :vault;
select is_empty('select * from vault_rows', 'the vault is gone');

\ir ../restore/_import.psql

select set_eq('select t, r from vault_rows', 'select t, r from before_rows',
  'every row comes back as it was');
select is((select count(*) from vault_rows), (select count(*) from before_rows),
  'and no more of them');

-- A column added by a later migration must be added to _import.psql, then here.
select set_eq(
  $$ select table_name::text, count(*)::int from information_schema.columns
     where table_schema = 'public' and is_generated = 'NEVER'
       and table_name in ('vaults', 'members', 'accounts', 'categories',
                          'recurring_rules', 'transactions', 'budgets')
     group by table_name $$,
  $$ values ('vaults', 6), ('members', 8), ('accounts', 13), ('categories', 10),
            ('recurring_rules', 18), ('transactions', 15), ('budgets', 7) $$,
  'no column has been added that the import does not know about');

select * from finish();
rollback;
