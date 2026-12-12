-- Restores a backup file made by the app. See docs/RESTORE.md.
--
--   psql -d <url> -v file="C:\path\finance-backup.json" -f supabase/restore/restore.sql
--
-- Without `-v commit=1` it is a dry run: everything is done, then rolled back.
-- With `-v wipe=1` the existing data is deleted first, in the same transaction.
-- Without it, the database must be empty.

\set ON_ERROR_STOP on
\encoding UTF8
\if :{?file}
\else
  \warn 'Pass the backup file: -v file="C:\\path\\finance-backup.json"'
  \quit
\endif

\set backup `type :'file'`

begin;

select (:'backup')::jsonb ->> 'format' = '1' as format_ok \gset
\if :format_ok
\else
  do $$ begin raise exception 'Not a backup file this script understands'; end $$;
\endif

\if :{?wipe}
  delete from public.budgets;
  delete from public.transactions;
  delete from public.recurring_rules;
  delete from public.categories;
  delete from public.accounts;
  delete from public.invite_codes;
  delete from public.members;
  delete from public.vaults;
\else
  do $$ begin
    if exists (select 1 from public.vaults) then
      raise exception 'The database already has a vault. See docs/RESTORE.md about -v wipe=1';
    end if;
  end $$;
\endif

\ir _import.psql

\echo 'Rows in the database after the restore:'
select 'vaults' as table_name, count(*) from public.vaults
union all select 'members', count(*) from public.members
union all select 'accounts', count(*) from public.accounts
union all select 'categories', count(*) from public.categories
union all select 'recurring_rules', count(*) from public.recurring_rules
union all select 'transactions', count(*) from public.transactions
union all select 'budgets', count(*) from public.budgets;

\if :{?commit}
  commit;
  \echo 'Restored.'
\else
  rollback;
  \echo 'Dry run only: nothing was changed. Add -v commit=1 to restore for real.'
\endif
