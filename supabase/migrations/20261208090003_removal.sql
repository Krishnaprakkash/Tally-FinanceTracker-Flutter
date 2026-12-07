-- "Remove" on accounts and categories: delete-if-empty, else closed.
--
-- The client chooses, but it may be offline and not know about another phone's
-- transactions. The server therefore never rejects such a delete: it turns it
-- into a close, and it revives a deleted row that a late transaction lands on.
-- Either arrival order ends the same: no live transaction on a deleted row.
--
-- What it does reject (error in_use_by_rule) is closing or deleting a row that
-- an active recurring rule uses.

-- A soft delete of a row with live transactions becomes a close.
create function public.close_instead_of_delete()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_used boolean;
begin
  if tg_table_name = 'accounts' then
    v_used := exists (
      select 1 from public.transactions
      where vault_id = new.vault_id and account_id = new.id and deleted_at is null
    ) or exists (
      select 1 from public.transactions
      where vault_id = new.vault_id and to_account_id = new.id and deleted_at is null
    );
  else
    v_used := exists (
      select 1 from public.transactions
      where vault_id = new.vault_id and category_id = new.id and deleted_at is null
    );
  end if;

  if v_used then
    new.deleted_at := null;
    new.closed := true;
  end if;
  return new;
end;
$$;

create function public.block_removal_in_use()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.recurring_rules r
    where r.vault_id = new.vault_id and r.active and r.deleted_at is null
      and case when tg_table_name = 'accounts'
            then new.id = r.account_id or new.id = r.to_account_id
            else new.id = r.category_id
          end
  ) then
    raise exception 'in_use_by_rule';
  end if;
  return new;
end;
$$;

-- A live transaction arriving for a deleted account or category brings it back
-- as closed. client_modified_at is left alone, so the stale-write trigger passes.
-- FOR SHARE makes a concurrent delete wait, or be waited for.
create function public.revive_referenced_rows()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  perform 1 from public.accounts
  where id in (new.account_id, new.to_account_id) for share;
  update public.accounts set deleted_at = null, closed = true
  where id in (new.account_id, new.to_account_id) and deleted_at is not null;

  if new.category_id is not null then
    perform 1 from public.categories where id = new.category_id for share;
    update public.categories set deleted_at = null, closed = true
    where id = new.category_id and deleted_at is not null;
  end if;
  return null;
end;
$$;

create trigger t20_close_instead_of_delete before update on public.accounts
  for each row when (old.deleted_at is null and new.deleted_at is not null)
  execute function public.close_instead_of_delete();
create trigger t20_close_instead_of_delete before update on public.categories
  for each row when (old.deleted_at is null and new.deleted_at is not null)
  execute function public.close_instead_of_delete();

create trigger t30_block_removal_in_use before update on public.accounts
  for each row when ((new.closed and not old.closed)
                     or (old.deleted_at is null and new.deleted_at is not null))
  execute function public.block_removal_in_use();
create trigger t30_block_removal_in_use before update on public.categories
  for each row when ((new.closed and not old.closed)
                     or (old.deleted_at is null and new.deleted_at is not null))
  execute function public.block_removal_in_use();

create trigger t50_revive_referenced_rows after insert or update on public.transactions
  for each row when (new.deleted_at is null)
  execute function public.revive_referenced_rows();

revoke all on function
  public.close_instead_of_delete(), public.block_removal_in_use(),
  public.revive_referenced_rows()
  from public, anon, authenticated;
