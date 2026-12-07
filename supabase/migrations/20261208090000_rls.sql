-- Row level security and API grants (PLAN.md section 3).
--
-- A row is visible when its vault is that of the caller's active member row.
-- vaults, members, invite_codes and recurring_rules have no write grants: they
-- change only through SECURITY DEFINER RPCs, which enforce the admin rules.
-- Synced tables have no DELETE grant, because deletes are soft (deleted_at).

-- Not exposed by the Data API.
create schema private;
revoke all on schema private from public;
grant usage on schema private to authenticated;

-- SECURITY DEFINER so that the policy on members does not recurse into itself.
create function private.my_vault_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select vault_id from public.members
  where auth_uid = (select auth.uid()) and active;
$$;

create function private.my_admin_vault_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select vault_id from public.members
  where auth_uid = (select auth.uid()) and active and role = 'admin';
$$;

revoke all on function private.my_vault_ids(), private.my_admin_vault_ids()
  from public, anon, authenticated;
grant execute on function private.my_vault_ids(), private.my_admin_vault_ids()
  to authenticated;

-- Trigger functions need no EXECUTE grant to fire.
revoke all on function
  public.ignore_stale_write(), public.set_updated_at(), public.check_vault_timezone()
  from public, anon, authenticated;

grant select on
  public.vaults, public.members, public.invite_codes, public.recurring_rules
  to authenticated;
grant select, insert, update on
  public.accounts, public.categories, public.transactions, public.budgets
  to authenticated;

create policy vaults_member_read on public.vaults
  for select to authenticated
  using (id in (select private.my_vault_ids()));

create policy members_member_read on public.members
  for select to authenticated
  using (vault_id in (select private.my_vault_ids()));

create policy invite_codes_admin_read on public.invite_codes
  for select to authenticated
  using (vault_id in (select private.my_admin_vault_ids()));

create policy recurring_rules_member_read on public.recurring_rules
  for select to authenticated
  using (vault_id in (select private.my_vault_ids()));

create policy accounts_member_all on public.accounts
  for all to authenticated
  using (vault_id in (select private.my_vault_ids()))
  with check (vault_id in (select private.my_vault_ids()));

create policy categories_member_all on public.categories
  for all to authenticated
  using (vault_id in (select private.my_vault_ids()))
  with check (vault_id in (select private.my_vault_ids()));

create policy transactions_member_all on public.transactions
  for all to authenticated
  using (vault_id in (select private.my_vault_ids()))
  with check (vault_id in (select private.my_vault_ids()));

create policy budgets_member_all on public.budgets
  for all to authenticated
  using (vault_id in (select private.my_vault_ids()))
  with check (vault_id in (select private.my_vault_ids()));
