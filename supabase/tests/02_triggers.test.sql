-- updated_at is server-set and advances; a stale client_modified_at write is a
-- no-op; realtime, indexes and locked-down privileges are in place.
begin;
set local search_path = public, extensions;
select no_plan();
\ir _fixtures.psql

insert into transactions (id, vault_id, account_id, type, amount_minor, category_id, occurred_on, created_by)
values ('a5000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000000',
        'a2000000-0000-4000-8000-000000000001', 'expense', 100,
        'a3000000-0000-4000-8000-000000000001', '2026-01-15', 'a1000000-0000-4000-8000-000000000001');
insert into budgets (id, vault_id, category_id, monthly_limit_minor)
values ('a6000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000000',
        'a3000000-0000-4000-8000-000000000001', 100);

-- updated_at. now() is fixed for the whole transaction, so rows are back-dated
-- with the trigger off to show that an update moves the value forward.
insert into categories (id, vault_id, name, kind, icon, color, updated_at)
values ('a3000000-0000-4000-8000-000000000009', 'a0000000-0000-4000-8000-000000000000',
        'Dated', 'expense', 'x', '#000000', '2000-01-01');
select is((select updated_at from categories where id = 'a3000000-0000-4000-8000-000000000009'),
  now(), 'insert ignores a client-supplied updated_at');

update categories set updated_at = '2000-01-01' where id = 'a3000000-0000-4000-8000-000000000009';
select is((select updated_at from categories where id = 'a3000000-0000-4000-8000-000000000009'),
  now(), 'update ignores a client-supplied updated_at');

create function pg_temp.advances(tbl regclass) returns boolean language plpgsql as $$
declare
  advanced boolean;
  -- Only the fixture vault's rows, never real data.
  fixture text := format('%I = %L',
    case when tbl = 'public.vaults'::regclass then 'id' else 'vault_id' end,
    'a0000000-0000-4000-8000-000000000000');
begin
  execute format('alter table %s disable trigger t90_set_updated_at', tbl);
  execute format('update %s set updated_at = %L where %s', tbl, '2000-01-01', fixture);
  execute format('alter table %s enable trigger t90_set_updated_at', tbl);
  -- A no-op assignment is still an update.
  execute format('update %s set id = id where %s', tbl, fixture);
  execute format('select bool_and(updated_at = now()) from %s where %s', tbl, fixture) into advanced;
  return advanced;
end;
$$;

insert into recurring_rules
  (vault_id, type, amount_minor, account_id, category_id, freq, start_on, next_run_on, created_by)
values
  ('a0000000-0000-4000-8000-000000000000', 'expense', 100, 'a2000000-0000-4000-8000-000000000001',
   'a3000000-0000-4000-8000-000000000001', 'daily', '2026-01-01', '2026-01-01',
   'a1000000-0000-4000-8000-000000000001');

select ok(pg_temp.advances(t::regclass), t || ': updated_at advances on update')
from unnest(array['vaults', 'members', 'accounts', 'categories',
                  'recurring_rules', 'transactions', 'budgets']) as t;

-- Newest edit wins, on all four client-writable tables. Each row starts at
-- client_modified_at = now().
create function pg_temp.newest_wins(tbl regclass, row_id uuid)
returns setof text language plpgsql as $$
declare
  hit int;
  gone timestamptz;
begin
  execute format('update %s set deleted_at = null, client_modified_at = now() - interval ''1 day'' where id = $1', tbl)
    using row_id;
  get diagnostics hit = row_count;
  return next extensions.is(hit, 0, tbl || ': stale write touches no row');

  execute format('update %s set deleted_at = now(), client_modified_at = now() - interval ''1 day'' where id = $1', tbl)
    using row_id;
  execute format('select deleted_at from %s where id = $1', tbl) into gone using row_id;
  return next extensions.ok(gone is null, tbl || ': stale delete is ignored');

  execute format('update %s set client_modified_at = now() where id = $1', tbl) using row_id;
  get diagnostics hit = row_count;
  return next extensions.is(hit, 1, tbl || ': write with an equal timestamp applies');

  execute format('update %s set deleted_at = now(), client_modified_at = now() + interval ''1 minute'' where id = $1', tbl)
    using row_id;
  execute format('select deleted_at from %s where id = $1', tbl) into gone using row_id;
  return next extensions.ok(gone is not null, tbl || ': newer write applies');
end;
$$;

-- The account and category here are unused, so a soft delete stays a delete
-- (07_removal covers the used ones).
select * from pg_temp.newest_wins('accounts', 'a2000000-0000-4000-8000-000000000002');
select * from pg_temp.newest_wins('categories', 'a3000000-0000-4000-8000-000000000009');
select * from pg_temp.newest_wins('transactions', 'a5000000-0000-4000-8000-000000000001');
select * from pg_temp.newest_wins('budgets', 'a6000000-0000-4000-8000-000000000001');

-- The client pushes with upsert, so the same rule must hold there.
insert into accounts (id, vault_id, owner_member_id, name, type, client_modified_at)
values ('a2000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000000',
        'a1000000-0000-4000-8000-000000000001', 'Stale name', 'cash', now() - interval '1 day')
on conflict (id) do update
  set name = excluded.name, client_modified_at = excluded.client_modified_at;
select is((select name from accounts where id = 'a2000000-0000-4000-8000-000000000002'),
  'Cash A', 'stale upsert is a no-op');

insert into accounts (id, vault_id, owner_member_id, name, type, client_modified_at)
values ('a2000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000000',
        'a1000000-0000-4000-8000-000000000001', 'New name', 'cash', now() + interval '1 minute')
on conflict (id) do update
  set name = excluded.name, client_modified_at = excluded.client_modified_at;
select is((select name from accounts where id = 'a2000000-0000-4000-8000-000000000002'),
  'New name', 'newer upsert applies');

-- Realtime.
select set_eq(
  $$select tablename::text from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public'$$,
  array['vaults', 'members', 'accounts', 'categories', 'recurring_rules', 'transactions', 'budgets'],
  'realtime publishes the synced tables and not invite_codes');

-- Pull-cursor indexes.
select has_index('public', t::name, (t || '_vault_updated_idx')::name,
                 array['vault_id', 'updated_at']::name[], t || ' has the (vault_id, updated_at) index')
from unnest(array['members', 'accounts', 'categories', 'recurring_rules',
                  'transactions', 'budgets']) as t;

-- Nothing is reachable by the API roles by accident.
select ok(c.relrowsecurity, c.relname || ' has RLS enabled')
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
order by c.relname;

select ok(not has_table_privilege('anon', c.oid, 'select, insert, update, delete, truncate'),
          'anon has no access to ' || c.relname)
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
order by c.relname;

select ok(not has_table_privilege('authenticated', c.oid, 'truncate'),
          'authenticated cannot truncate ' || c.relname)
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
order by c.relname;

select * from finish();
rollback;
