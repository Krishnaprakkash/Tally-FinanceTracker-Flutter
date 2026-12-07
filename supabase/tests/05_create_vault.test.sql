-- create_vault. The success path needs an empty vaults table, so once the real
-- vault exists only the refusal is tested. Real rows are never touched.
begin;
set local search_path = public, extensions;
select no_plan();
\ir _impersonate.psql

select not exists (select 1 from vaults) as empty \gset

\if :empty
select pg_temp.act_as('c9000000-0000-4000-8000-000000000001');
select throws_ok($$select create_vault('Home', 'Asha', 'Mars/Base')$$, '23514', null,
  'unknown timezone is rejected');
select lives_ok($$select create_vault('Home', ' Asha ')$$, 'first create_vault succeeds');
select is((select role::text || '/' || display_name from members), 'admin/Asha', 'creator is admin');
select is((select timezone from vaults), 'Asia/Kolkata', 'default timezone');
select results_eq('select type::text, name from accounts',
  $$values ('cash', 'Asha''s Cash')$$, 'creator gets a cash account');
select results_eq('select kind::text, count(*) from categories group by kind order by kind::text',
  $$values ('expense', 16::bigint), ('income', 5::bigint)$$, 'categories are seeded');
select is((select max(client_modified_at) from categories), 'epoch'::timestamptz,
  'any phone edit beats a seeded row');
\endif

select pg_temp.act_as('c9000000-0000-4000-8000-000000000002');
select throws_ok($$select create_vault('Second', 'Mallory')$$, 'P0001', 'vault_exists',
  'second create_vault fails');

select * from finish();
rollback;
