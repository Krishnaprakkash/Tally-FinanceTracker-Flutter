-- Shared triggers and the realtime publication.
--
-- Trigger names carry a number because Postgres fires same-timing triggers in
-- name order: a stale write is dropped before anything else looks at it.

-- Newest edit wins. Returning null skips the row without an error, both for a
-- plain UPDATE and for the update arm of an upsert. An equal timestamp applies,
-- so server-side updates that leave client_modified_at alone still work.
create function public.ignore_stale_write()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.client_modified_at < old.client_modified_at then
    return null;
  end if;
  return new;
end;
$$;

-- updated_at drives the pull cursor, so only the server sets it.
create function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create function public.check_vault_timezone()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not exists (select 1 from pg_catalog.pg_timezone_names where name = new.timezone) then
    raise exception 'unknown timezone: %', new.timezone using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger t10_ignore_stale_write before update on public.accounts
  for each row execute function public.ignore_stale_write();
create trigger t10_ignore_stale_write before update on public.categories
  for each row execute function public.ignore_stale_write();
create trigger t10_ignore_stale_write before update on public.transactions
  for each row execute function public.ignore_stale_write();
create trigger t10_ignore_stale_write before update on public.budgets
  for each row execute function public.ignore_stale_write();

create trigger t20_check_timezone before insert or update of timezone on public.vaults
  for each row execute function public.check_vault_timezone();

create trigger t90_set_updated_at before insert or update on public.vaults
  for each row execute function public.set_updated_at();
create trigger t90_set_updated_at before insert or update on public.members
  for each row execute function public.set_updated_at();
create trigger t90_set_updated_at before insert or update on public.accounts
  for each row execute function public.set_updated_at();
create trigger t90_set_updated_at before insert or update on public.categories
  for each row execute function public.set_updated_at();
create trigger t90_set_updated_at before insert or update on public.recurring_rules
  for each row execute function public.set_updated_at();
create trigger t90_set_updated_at before insert or update on public.transactions
  for each row execute function public.set_updated_at();
create trigger t90_set_updated_at before insert or update on public.budgets
  for each row execute function public.set_updated_at();

-- Everything the app pulls. invite_codes is never synced.
alter publication supabase_realtime add table
  public.vaults, public.members, public.accounts, public.categories,
  public.recurring_rules, public.transactions, public.budgets;
