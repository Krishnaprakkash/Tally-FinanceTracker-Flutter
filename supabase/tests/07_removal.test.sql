-- Delete-if-empty else closed, and no removal under an active recurring rule.
-- Runs as a member, as the app's pushes do.
begin;
set local search_path = public, extensions;
select no_plan();
\ir _fixtures.psql
\ir _impersonate.psql

\set vault '''a0000000-0000-4000-8000-000000000000'''
\set me '''a1000000-0000-4000-8000-000000000001'''
\set bank '''a2000000-0000-4000-8000-000000000001'''
\set cash '''a2000000-0000-4000-8000-000000000002'''
\set food '''a3000000-0000-4000-8000-000000000001'''
\set salary '''a3000000-0000-4000-8000-000000000002'''
\set rule '''a7000000-0000-4000-8000-000000000001'''

select pg_temp.act_as('a9000000-0000-4000-8000-000000000001');

-- Close blocked by an active rule.
select create_recurring_rule(:rule, 'transfer', 100, :bank, 'daily',
  (now() at time zone 'Asia/Kolkata')::date + 30, p_to_account_id => :cash);
select create_recurring_rule('a7000000-0000-4000-8000-000000000002', 'expense', 100, :bank,
  'daily', (now() at time zone 'Asia/Kolkata')::date + 30, p_category_id => :food);

select throws_ok(format('update accounts set closed = true where id = %L', :bank),
  'P0001', 'in_use_by_rule', 'cannot close a rule''s source account');
select throws_ok(format('update accounts set closed = true where id = %L', :cash),
  'P0001', 'in_use_by_rule', 'cannot close a rule''s destination account');
select throws_ok(format('update accounts set deleted_at = now() where id = %L', :bank),
  'P0001', 'in_use_by_rule', 'cannot delete it either');
select throws_ok(format('update categories set closed = true where id = %L', :food),
  'P0001', 'in_use_by_rule', 'cannot close a rule''s category');

select set_recurring_rule_active(:rule, false);
select lives_ok(format('update accounts set closed = true where id = %L', :cash),
  'a paused rule does not block');
select throws_ok(format('select set_recurring_rule_active(%L, true)', :rule),
  'P0001', 'account_not_available', 'cannot resume onto a closed account');
update accounts set closed = false where id = :cash;
select delete_recurring_rule('a7000000-0000-4000-8000-000000000002');
select lives_ok(format('update categories set closed = true where id = %L', :food),
  'a deleted rule does not block');
update categories set closed = false where id = :food;

-- Empty rows are really deleted.
update categories set deleted_at = now() where id = :salary;
select ok((select deleted_at is not null and not closed from categories where id = :salary),
  'unused category is deleted');
update accounts set deleted_at = now() where id = :cash;
select ok((select deleted_at is not null from accounts where id = :cash),
  'unused account is deleted');

-- A late transaction brings deleted rows back as closed.
insert into transactions (id, vault_id, account_id, to_account_id, type, amount_minor, occurred_on, created_by)
values ('a5000000-0000-4000-8000-000000000001', :vault, :bank, :cash, 'transfer', 100, '2027-01-01', :me);
select ok((select deleted_at is null and closed from accounts where id = :cash),
  'transaction onto a deleted account revives it as closed');
insert into transactions (vault_id, account_id, type, amount_minor, category_id, occurred_on, created_by)
values (:vault, :bank, 'income', 100, :salary, '2027-01-01', :me);
select ok((select deleted_at is null and closed from categories where id = :salary),
  'transaction onto a deleted category revives it as closed');

-- A delete of a row with history becomes a close.
update accounts set closed = false where id = :cash;
update accounts set deleted_at = now() where id = :cash;
select ok((select deleted_at is null and closed from accounts where id = :cash),
  'deleting a transfer destination closes it');
update categories set closed = false where id = :salary;
update categories set deleted_at = now() where id = :salary;
select ok((select deleted_at is null and closed from categories where id = :salary),
  'deleting a used category closes it');

-- Only live transactions count.
update transactions set deleted_at = now() where id = 'a5000000-0000-4000-8000-000000000001';
update accounts set deleted_at = now() where id = :cash;
select ok((select deleted_at is not null from accounts where id = :cash),
  'account with only deleted transactions is deleted');

select * from finish();
rollback;
