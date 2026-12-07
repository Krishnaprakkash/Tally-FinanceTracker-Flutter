-- The recurring generator and rule RPCs. The generator is always limited to a
-- fixture rule, so real rules are never touched.
begin;
set local search_path = public, extensions;
select no_plan();
\ir _fixtures.psql
\ir _impersonate.psql

\set admin '''a9000000-0000-4000-8000-000000000001'''
\set admin_b '''b9000000-0000-4000-8000-000000000001'''
\set vault '''a0000000-0000-4000-8000-000000000000'''
\set bank '''a2000000-0000-4000-8000-000000000001'''
\set cash '''a2000000-0000-4000-8000-000000000002'''
\set food '''a3000000-0000-4000-8000-000000000001'''

-- A rule inserted directly, with next_run_on as create_recurring_rule sets it.
create function pg_temp.rule(
  freq public.recurring_freq, n int, dom int, start_on date, end_on date default null)
returns uuid language sql as $$
  insert into public.recurring_rules (vault_id, type, amount_minor, account_id, category_id,
    created_by, freq, interval_n, day_of_month, start_on, end_on, next_run_on)
  values ('a0000000-0000-4000-8000-000000000000', 'expense', 100,
    'a2000000-0000-4000-8000-000000000001', 'a3000000-0000-4000-8000-000000000001',
    'a1000000-0000-4000-8000-000000000001', freq, n, dom, start_on, end_on,
    private.next_occurrence(freq, n, dom::smallint, start_on, start_on))
  returning id;
$$;

create function pg_temp.run(rule uuid, at timestamptz) returns int language sql as $$
  select private.generate_due_recurring(at, rule);
$$;

create function pg_temp.dates(rule uuid) returns date[] language sql as $$
  select array_agg(occurrence_date order by occurrence_date)
  from public.transactions where recurring_rule_id = rule and deleted_at is null;
$$;

-- Schedules. Each single run is also a backfill after a gap.
select pg_temp.rule('weekly', 1, null, '2027-01-04') as r \gset
select pg_temp.run(:'r', '2027-01-25 06:00+00');
select is(pg_temp.dates(:'r'), '{2027-01-04,2027-01-11,2027-01-18,2027-01-25}'::date[], 'weekly');

select pg_temp.rule('weekly', 2, null, '2027-01-04') as r \gset
select pg_temp.run(:'r', '2027-02-01 06:00+00');
select is(pg_temp.dates(:'r'), '{2027-01-04,2027-01-18,2027-02-01}'::date[], 'bi-weekly');

select pg_temp.rule('daily', 10, null, '2027-01-25') as r \gset
select pg_temp.run(:'r', '2027-02-14 06:00+00');
select is(pg_temp.dates(:'r'), '{2027-01-25,2027-02-04,2027-02-14}'::date[], 'every 10 days');

select pg_temp.rule('monthly', 1, 31, '2027-01-31') as r \gset
select pg_temp.run(:'r', '2027-04-30 06:00+00');
select is(pg_temp.dates(:'r'), '{2027-01-31,2027-02-28,2027-03-31,2027-04-30}'::date[],
  'monthly on the 31st clamps to month end without drifting');

select pg_temp.rule('monthly', 1, 31, '2028-01-31') as r \gset
select pg_temp.run(:'r', '2028-02-29 06:00+00');
select is(pg_temp.dates(:'r'), '{2028-01-31,2028-02-29}'::date[], 'leap February');

select pg_temp.rule('monthly', 1, 5, '2027-01-20') as r \gset
select pg_temp.run(:'r', '2027-03-05 06:00+00');
select is(pg_temp.dates(:'r'), '{2027-02-05,2027-03-05}'::date[],
  'a day before the start date begins next month');

select pg_temp.rule('monthly', 3, 15, '2027-11-01') as r \gset
select pg_temp.run(:'r', '2028-05-15 06:00+00');
select is(pg_temp.dates(:'r'), '{2027-11-15,2028-02-15,2028-05-15}'::date[], 'every 3 months');

select pg_temp.rule('yearly', 1, null, '2028-02-29') as r \gset
select pg_temp.run(:'r', '2032-03-01 06:00+00');
select is(pg_temp.dates(:'r'),
  '{2028-02-29,2029-02-28,2030-02-28,2031-02-28,2032-02-29}'::date[], 'yearly from 29 Feb');

-- Generated rows, reruns and deleted occurrences.
select pg_temp.rule('daily', 1, null, '2027-03-01') as r \gset
select is(pg_temp.run(:'r', '2027-03-03 06:00+00'), 3, 'returns the number created');
select ok(
  (select bool_and(occurred_on = occurrence_date and client_modified_at = 'epoch'
     and created_by = 'a1000000-0000-4000-8000-000000000001' and amount_minor = 100)
   from transactions where recurring_rule_id = :'r'),
  'generated rows follow the template and lose to any phone edit');
select is((select next_run_on from recurring_rules where id = :'r'), '2027-03-04'::date,
  'next_run_on advances');
select is(pg_temp.run(:'r', '2027-03-03 06:00+00'), 0, 'rerun creates nothing');

update transactions set deleted_at = now()
where recurring_rule_id = :'r' and occurrence_date = '2027-03-02';
update recurring_rules set next_run_on = start_on where id = :'r';
select is(pg_temp.run(:'r', '2027-03-03 06:00+00'), 0,
  'even from the start again: no duplicates, deleted occurrence stays deleted');
select is(pg_temp.dates(:'r'), '{2027-03-01,2027-03-03}'::date[], 'deleted occurrence is gone');

-- End date.
select pg_temp.rule('daily', 1, null, '2027-03-01', '2027-03-02') as r \gset
select is(pg_temp.run(:'r', '2027-03-10 06:00+00'), 2, 'nothing after the end date');
select is((select active from recurring_rules where id = :'r'), false, 'finished rule is inactive');

-- Timezone: 23:30 UTC is already the next day in IST.
select pg_temp.rule('daily', 1, null, '2027-03-11') as r \gset
update vaults set timezone = 'UTC' where id = :vault;
select is(pg_temp.run(:'r', '2027-03-10 23:30+00'), 0, 'not yet due in UTC');
update vaults set timezone = 'Asia/Kolkata' where id = :vault;
select is(pg_temp.run(:'r', '2027-03-10 23:30+00'), 1, 'due in IST');

-- RPCs, relative to the real today of the vault.
select (now() at time zone 'Asia/Kolkata')::date as today \gset
\set id '''a7000000-0000-4000-8000-000000000001'''

select pg_temp.act_as(:admin);
select throws_ok('select private.generate_due_recurring()', '42501', null,
  'clients cannot run the generator');
select throws_ok(
  format($$select create_recurring_rule(gen_random_uuid(), 'expense', 100, %L, 'daily', %L,
    p_category_id => %L)$$, :bank, :'today'::date - 400, :food),
  'P0001', 'start_too_old', 'start date over a year back is refused');
select throws_ok(
  format($$select create_recurring_rule(gen_random_uuid(), 'expense', 100,
    'b2000000-0000-4000-8000-000000000001', 'daily', %L, p_category_id => %L)$$, :'today', :food),
  'P0001', 'account_not_available', 'another vault''s account is refused');
select throws_ok(
  format($$select create_recurring_rule(gen_random_uuid(), 'expense', 100, %L, 'monthly', %L,
    p_category_id => %L)$$, :bank, :'today', :food),
  '23514', null, 'monthly needs a day of month');

select create_recurring_rule(:id, 'expense', 500, :bank, 'daily', :'today'::date - 2,
  p_category_id => :food);
select is(array_length(pg_temp.dates(:id), 1), 3, 'creating backfills up to today');

select update_recurring_rule(:id, 'expense', 900, :bank, 'daily', :'today'::date - 5,
  p_category_id => :food);
select is((select array_agg(amount_minor order by occurrence_date) from transactions
           where recurring_rule_id = :id), '{500,500,500}'::bigint[],
  'an edit leaves generated rows alone and fills in no past dates');
select is((select next_run_on from recurring_rules where id = :id), :'today'::date + 1,
  'edited rule carries on tomorrow');

select set_recurring_rule_active(:id, false);
reset role;
update recurring_rules set next_run_on = :'today'::date - 1 where id = :id;
delete from transactions where recurring_rule_id = :id and occurrence_date >= :'today'::date - 1;
select is(pg_temp.run(:id, now()), 0, 'paused rule generates nothing');
select pg_temp.act_as(:admin);
select set_recurring_rule_active(:id, true);
select is(pg_temp.dates(:id), array[:'today'::date - 2, :'today'::date],
  'resuming does not fill in the paused days');

select pg_temp.act_as(:admin_b);
select throws_ok(format('select delete_recurring_rule(%L)', :id), 'P0001', 'rule_not_found',
  'cannot delete another vault''s rule');

select pg_temp.act_as('c9000000-0000-4000-8000-000000000001');
select throws_ok(format('select set_recurring_rule_active(%L, false)', :id), '42501',
  'not_member', 'a non-member cannot write rules');

select pg_temp.act_as(:admin);
select delete_recurring_rule(:id);
select ok((select deleted_at is not null and not active from recurring_rules where id = :id),
  'rule is soft-deleted');
select is(array_length(pg_temp.dates(:id), 1), 2, 'its transactions stay');

reset role;
select is((select count(*) from cron.job
           where jobname = 'generate-recurring' and active), 1::bigint, 'daily job is scheduled');

select * from finish();
rollback;
