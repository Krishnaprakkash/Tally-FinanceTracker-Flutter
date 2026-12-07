-- RLS: members reach their own vault only, outsiders nothing, and the
-- admin-managed and rule tables cannot be written directly.
begin;
set local search_path = public, extensions;
select no_plan();
\ir _fixtures.psql
\ir _impersonate.psql

insert into members (id, vault_id, auth_uid, display_name) values
  ('a1000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000000',
   'a9000000-0000-4000-8000-000000000002', 'Member A');
insert into invite_codes (code_hash, vault_id, kind, expires_at) values
  ('test-hash-a', 'a0000000-0000-4000-8000-000000000000', 'join', now() + interval '1 hour');
insert into transactions (vault_id, account_id, type, amount_minor, category_id, occurred_on, created_by) values
  ('a0000000-0000-4000-8000-000000000000', 'a2000000-0000-4000-8000-000000000001', 'expense', 100,
   'a3000000-0000-4000-8000-000000000001', '2026-01-15', 'a1000000-0000-4000-8000-000000000001');
insert into budgets (vault_id, category_id, monthly_limit_minor) values
  ('a0000000-0000-4000-8000-000000000000', 'a3000000-0000-4000-8000-000000000001', 100);
insert into recurring_rules
  (vault_id, type, amount_minor, account_id, category_id, freq, start_on, next_run_on, created_by)
values
  ('a0000000-0000-4000-8000-000000000000', 'expense', 100, 'a2000000-0000-4000-8000-000000000001',
   'a3000000-0000-4000-8000-000000000001', 'daily', '2026-01-01', '2026-01-01',
   'a1000000-0000-4000-8000-000000000001');

create temp table t (name text);
insert into t values ('vaults'), ('members'), ('invite_codes'), ('accounts'),
  ('categories'), ('recurring_rules'), ('transactions'), ('budgets');
grant select on t to authenticated;

create function pg_temp.rows_in(tbl text) returns bigint language plpgsql as $$
declare n bigint;
begin
  execute format('select count(*) from public.%I', tbl) into n;
  return n;
end;
$$;

-- Outsider: signed in, member of nothing.
select pg_temp.act_as('c9000000-0000-4000-8000-000000000001');
select is(pg_temp.rows_in(name), 0::bigint, 'outsider sees nothing in ' || name) from t;
select throws_ok(
  $$insert into accounts (vault_id, owner_member_id, name, type)
    values ('a0000000-0000-4000-8000-000000000000', 'a1000000-0000-4000-8000-000000000001', 'x', 'bank')$$,
  '42501', null, 'outsider cannot insert');

-- A removed member is an outsider.
reset role;
update members set active = false where id = 'a1000000-0000-4000-8000-000000000002';
select pg_temp.act_as('a9000000-0000-4000-8000-000000000002');
select is(pg_temp.rows_in(name), 0::bigint, 'inactive member sees nothing in ' || name) from t;
reset role;
update members set active = true where id = 'a1000000-0000-4000-8000-000000000002';

-- Member of A.
select pg_temp.act_as('a9000000-0000-4000-8000-000000000002');
select results_eq('select id from vaults',
  $$values ('a0000000-0000-4000-8000-000000000000'::uuid)$$, 'member sees only their vault');
select ok(pg_temp.rows_in(name) > 0, 'member reads ' || name) from t where name <> 'invite_codes';
select is(pg_temp.rows_in('invite_codes'), 0::bigint, 'non-admin sees no codes');
select is((select count(*) from accounts where vault_id = 'b0000000-0000-4000-8000-000000000000'),
  0::bigint, 'member cannot read another vault');

select lives_ok(
  $$insert into accounts (id, vault_id, owner_member_id, name, type)
    values ('a2000000-0000-4000-8000-000000000009', 'a0000000-0000-4000-8000-000000000000',
            'a1000000-0000-4000-8000-000000000001', 'New', 'bank')$$,
  'member can add an account for anyone in the vault');
select lives_ok(
  $$insert into accounts (id, vault_id, owner_member_id, name, type)
    values ('a2000000-0000-4000-8000-000000000009', 'a0000000-0000-4000-8000-000000000000',
            'a1000000-0000-4000-8000-000000000001', 'Renamed', 'bank')
    on conflict (id) do update set name = excluded.name$$,
  'member can upsert');

select throws_ok(
  $$insert into accounts (vault_id, owner_member_id, name, type)
    values ('b0000000-0000-4000-8000-000000000000', 'b1000000-0000-4000-8000-000000000001', 'x', 'bank')$$,
  '42501', null, 'cannot insert into another vault');
select throws_ok(
  $$update categories set vault_id = 'b0000000-0000-4000-8000-000000000000'
    where id = 'a3000000-0000-4000-8000-000000000002'$$,
  '42501', null, 'cannot move a row to another vault');
update accounts set name = 'Hijacked' where id = 'b2000000-0000-4000-8000-000000000001';
reset role;
select is((select name from accounts where id = 'b2000000-0000-4000-8000-000000000001'),
  'Bank B', 'cannot update another vault''s row');

-- Admin of A.
select pg_temp.act_as('a9000000-0000-4000-8000-000000000001');
select is(pg_temp.rows_in('invite_codes'), 1::bigint, 'admin sees the vault''s codes');

-- No direct writes, even for an admin.
select throws_ok(
  $$update members set role = 'admin' where id = 'a1000000-0000-4000-8000-000000000002'$$,
  '42501', null, 'members is written only through RPCs');
select throws_ok(
  $$update invite_codes set expires_at = now() where code_hash = 'test-hash-a'$$,
  '42501', null, 'invite_codes is written only through RPCs');
select throws_ok(
  $$update recurring_rules set active = false where vault_id = 'a0000000-0000-4000-8000-000000000000'$$,
  '42501', null, 'recurring_rules is read-only to clients');
select throws_ok(
  $$update vaults set name = 'x' where id = 'a0000000-0000-4000-8000-000000000000'$$,
  '42501', null, 'vaults is read-only to clients');
select throws_ok(
  $$delete from transactions where vault_id = 'a0000000-0000-4000-8000-000000000000'$$,
  '42501', null, 'rows cannot be hard-deleted');

reset role;

-- Function privileges.
select ok(not has_function_privilege('anon', p.oid, 'execute'), 'anon cannot execute ' || p.proname)
from pg_proc p
where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
  and p.proname in ('create_vault', 'create_invite', 'create_relink_code', 'revoke_invite',
                    'redeem_invite', 'redeem_relink', 'set_member_role', 'remove_member',
                    'my_vault_ids', 'my_admin_vault_ids');
select ok(not has_function_privilege('authenticated', p.oid, 'execute'),
          'authenticated cannot execute helper ' || p.proname)
from pg_proc p
where p.pronamespace = 'private'::regnamespace
  and p.proname not in ('my_vault_ids', 'my_admin_vault_ids');
select ok(p.proconfig::text like '%search_path=%', p.proname || ' pins search_path')
from pg_proc p
where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace) and p.prosecdef
  and p.proname <> 'rls_auto_enable';

select * from finish();
rollback;
