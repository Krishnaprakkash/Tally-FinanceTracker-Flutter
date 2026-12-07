-- Recurring rules: write RPCs, the generator and its daily schedule.
--
-- recurring_rules has no client write grants; these RPCs are the only way in.
-- Any active member may call them. They raise a stable key the app matches on:
-- not_signed_in, not_member, rule_not_found, account_not_available,
-- category_not_available, start_too_old, rule_ended.
--
-- next_run_on is the first occurrence not yet generated. A rule whose next
-- occurrence is past end_on is set inactive, so "active" means "will run".

alter table public.recurring_rules
  add constraint recurring_rules_interval_max check (interval_n <= 1000);

-- First occurrence on or after p_from (and never before p_start). Always counted
-- from p_start, so a clamped day (31st, 29 Feb) does not drift.
--   daily, weekly: every p_interval days or weeks from p_start.
--   monthly: day p_dom of every p_interval-th month, counting from p_start's month.
--   yearly: p_start's month and day every p_interval years.
-- A day past the end of a month becomes the month's last day.
create function private.next_occurrence(
  p_freq public.recurring_freq, p_interval integer, p_dom smallint,
  p_start date, p_from date)
returns date
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_from date := greatest(p_from, p_start);
  v_step integer;
  v_day integer;
  v_k integer;
  v_month date;
  v_date date;
begin
  if p_freq in ('daily', 'weekly') then
    v_step := p_interval * case when p_freq = 'weekly' then 7 else 1 end;
    return p_start + ((v_from - p_start + v_step - 1) / v_step) * v_step;
  end if;

  v_step := p_interval * case when p_freq = 'yearly' then 12 else 1 end;  -- months
  v_day := case when p_freq = 'monthly' then p_dom else extract(day from p_start) end;
  v_k := ((extract(year from v_from) - extract(year from p_start)) * 12
          + extract(month from v_from) - extract(month from p_start))::integer / v_step;
  loop
    v_month := (date_trunc('month', p_start::timestamp)
                + make_interval(months => v_k * v_step))::date;
    v_date := v_month + least(
      v_day, extract(day from v_month + interval '1 month - 1 day')::integer) - 1;
    if v_date >= v_from then
      return v_date;
    end if;
    v_k := v_k + 1;
  end loop;
end;
$$;

create function private.vault_today(p_vault uuid, p_now timestamptz default now())
returns date
language sql
stable
set search_path = ''
as $$
  select (p_now at time zone timezone)::date from public.vaults where id = p_vault;
$$;

-- Creates every transaction due up to today in each vault's timezone, and returns
-- how many. p_now and p_rule_id exist for tests and for the rule RPCs.
-- ON CONFLICT DO NOTHING: a soft-deleted occurrence still holds its
-- (rule, date) slot, so it never comes back.
create function private.generate_due_recurring(
  p_now timestamptz default now(), p_rule_id uuid default null)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  r record;
  v_next date;
  v_rows integer;
  v_count integer := 0;
begin
  for r in
    select rr.*, (p_now at time zone v.timezone)::date as today
    from public.recurring_rules rr
    join public.vaults v on v.id = rr.vault_id
    where rr.active and rr.deleted_at is null
      and (p_rule_id is null or rr.id = p_rule_id)
      and (rr.next_run_on <= (p_now at time zone v.timezone)::date
           or rr.next_run_on > rr.end_on)
    order by rr.id
    for update of rr
  loop
    v_next := r.next_run_on;
    while v_next <= r.today and (r.end_on is null or v_next <= r.end_on) loop
      insert into public.transactions (
        vault_id, account_id, to_account_id, type, amount_minor, category_id, note,
        occurred_on, created_by, recurring_rule_id, occurrence_date, client_modified_at)
      values (
        r.vault_id, r.account_id, r.to_account_id, r.type, r.amount_minor, r.category_id,
        r.note, v_next, r.created_by, r.id, v_next, 'epoch')
      on conflict (recurring_rule_id, occurrence_date) do nothing;
      get diagnostics v_rows = row_count;
      v_count := v_count + v_rows;
      v_next := private.next_occurrence(
        r.freq, r.interval_n, r.day_of_month, r.start_on, v_next + 1);
    end loop;

    update public.recurring_rules
    set next_run_on = v_next, active = (r.end_on is null or v_next <= r.end_on)
    where id = r.id;
  end loop;
  return v_count;
end;
$$;

create function private.require_member(out member_id uuid, out vault_id uuid)
language plpgsql
set search_path = ''
as $$
declare
  uid uuid := private.require_uid();
begin
  select m.id, m.vault_id into member_id, vault_id
  from public.members m where m.auth_uid = uid and m.active;
  if member_id is null then
    raise exception 'not_member' using errcode = '42501';
  end if;
end;
$$;

-- A rule may only point at open rows of its own vault. FOR SHARE makes a
-- concurrent close wait, so it then sees the rule and is blocked.
create function private.check_rule_refs(
  p_vault uuid, p_account uuid, p_to_account uuid, p_category uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_account uuid;
begin
  foreach v_account in array array_remove(array[p_account, p_to_account], null) loop
    perform 1 from public.accounts
    where id = v_account and vault_id = p_vault and not closed and deleted_at is null
    for share;
    if not found then
      raise exception 'account_not_available';
    end if;
  end loop;

  if p_category is not null then
    perform 1 from public.categories
    where id = p_category and vault_id = p_vault and not closed and deleted_at is null
    for share;
    if not found then
      raise exception 'category_not_available';
    end if;
  end if;
end;
$$;

-- Locks and returns a live rule of the vault.
create function private.lock_rule(p_rule_id uuid, p_vault uuid)
returns public.recurring_rules
language plpgsql
set search_path = ''
as $$
declare
  v_rule public.recurring_rules;
begin
  select * into v_rule from public.recurring_rules
  where id = p_rule_id and vault_id = p_vault and deleted_at is null
  for update;
  if not found then
    raise exception 'rule_not_found';
  end if;
  return v_rule;
end;
$$;

-- Where a changed or resumed rule carries on: today or later, and after anything
-- already generated, so the past is never filled in again.
create function private.resume_date(p_rule_id uuid, p_vault uuid)
returns date
language sql
stable
set search_path = ''
as $$
  select greatest(private.vault_today(p_vault), max(occurrence_date) + 1)
  from public.transactions where recurring_rule_id = p_rule_id;
$$;

-- A past start date is backfilled at once (up to one year, to limit the damage
-- of a mistyped year).
create function public.create_recurring_rule(
  p_id uuid,
  p_type public.transaction_type,
  p_amount_minor bigint,
  p_account_id uuid,
  p_freq public.recurring_freq,
  p_start_on date,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
  p_note text default null,
  p_interval_n integer default 1,
  p_day_of_month smallint default null,
  p_end_on date default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me record;
begin
  select * into me from private.require_member();
  if p_start_on < private.vault_today(me.vault_id) - interval '1 year' then
    raise exception 'start_too_old';
  end if;
  perform private.check_rule_refs(me.vault_id, p_account_id, p_to_account_id, p_category_id);

  insert into public.recurring_rules (
    id, vault_id, type, amount_minor, account_id, to_account_id, category_id, note,
    created_by, freq, interval_n, day_of_month, start_on, end_on, next_run_on)
  values (
    p_id, me.vault_id, p_type, p_amount_minor, p_account_id, p_to_account_id,
    p_category_id, p_note, me.member_id, p_freq, p_interval_n, p_day_of_month,
    p_start_on, p_end_on,
    -- An invalid schedule must reach the CHECK constraints, not fail in here.
    case
      when p_interval_n between 1 and 1000
           and (p_freq <> 'monthly' or p_day_of_month between 1 and 31)
      then private.next_occurrence(p_freq, p_interval_n, p_day_of_month, p_start_on, p_start_on)
      else p_start_on
    end);

  perform private.generate_due_recurring(p_rule_id => p_id);
end;
$$;

-- Takes the whole template and schedule. Occurrences already due are generated
-- from the old values first; the new ones apply from there on.
create function public.update_recurring_rule(
  p_id uuid,
  p_type public.transaction_type,
  p_amount_minor bigint,
  p_account_id uuid,
  p_freq public.recurring_freq,
  p_start_on date,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
  p_note text default null,
  p_interval_n integer default 1,
  p_day_of_month smallint default null,
  p_end_on date default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me record;
  v_old public.recurring_rules;
begin
  select * into me from private.require_member();
  v_old := private.lock_rule(p_id, me.vault_id);
  if p_start_on <> v_old.start_on
     and p_start_on < private.vault_today(me.vault_id) - interval '1 year' then
    raise exception 'start_too_old';
  end if;

  perform private.generate_due_recurring(p_rule_id => p_id);
  perform private.check_rule_refs(me.vault_id, p_account_id, p_to_account_id, p_category_id);

  update public.recurring_rules set
    type = p_type,
    amount_minor = p_amount_minor,
    account_id = p_account_id,
    to_account_id = p_to_account_id,
    category_id = p_category_id,
    note = p_note,
    freq = p_freq,
    interval_n = p_interval_n,
    day_of_month = p_day_of_month,
    start_on = p_start_on,
    end_on = p_end_on,
    next_run_on = case
      when p_interval_n between 1 and 1000
           and (p_freq <> 'monthly' or p_day_of_month between 1 and 31)
      then private.next_occurrence(p_freq, p_interval_n, p_day_of_month, p_start_on,
                                   private.resume_date(p_id, me.vault_id))
      else p_start_on
    end
  where id = p_id;

  perform private.generate_due_recurring(p_rule_id => p_id);
end;
$$;

-- Pause and resume. Nothing is generated for the paused period.
create function public.set_recurring_rule_active(p_id uuid, p_active boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me record;
  v_rule public.recurring_rules;
  v_next date;
begin
  select * into me from private.require_member();
  v_rule := private.lock_rule(p_id, me.vault_id);

  if not p_active then
    perform private.generate_due_recurring(p_rule_id => p_id);
    update public.recurring_rules set active = false where id = p_id;
    return;
  end if;
  if v_rule.active then
    return;
  end if;

  perform private.check_rule_refs(
    me.vault_id, v_rule.account_id, v_rule.to_account_id, v_rule.category_id);
  v_next := private.next_occurrence(
    v_rule.freq, v_rule.interval_n, v_rule.day_of_month, v_rule.start_on,
    private.resume_date(p_id, me.vault_id));
  if v_next > v_rule.end_on then
    raise exception 'rule_ended';
  end if;

  update public.recurring_rules set active = true, next_run_on = v_next where id = p_id;
  perform private.generate_due_recurring(p_rule_id => p_id);
end;
$$;

-- Soft delete. Generated transactions stay.
create function public.delete_recurring_rule(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me record;
begin
  select * into me from private.require_member();
  perform private.lock_rule(p_id, me.vault_id);
  update public.recurring_rules set active = false, deleted_at = now() where id = p_id;
end;
$$;

revoke all on function
  private.next_occurrence(public.recurring_freq, integer, smallint, date, date),
  private.vault_today(uuid, timestamptz),
  private.generate_due_recurring(timestamptz, uuid),
  private.require_member(),
  private.check_rule_refs(uuid, uuid, uuid, uuid),
  private.lock_rule(uuid, uuid),
  private.resume_date(uuid, uuid)
  from public, anon, authenticated;

revoke all on function
  public.create_recurring_rule(uuid, public.transaction_type, bigint, uuid,
    public.recurring_freq, date, uuid, uuid, text, integer, smallint, date),
  public.update_recurring_rule(uuid, public.transaction_type, bigint, uuid,
    public.recurring_freq, date, uuid, uuid, text, integer, smallint, date),
  public.set_recurring_rule_active(uuid, boolean),
  public.delete_recurring_rule(uuid)
  from public, anon, authenticated;
grant execute on function
  public.create_recurring_rule(uuid, public.transaction_type, bigint, uuid,
    public.recurring_freq, date, uuid, uuid, text, integer, smallint, date),
  public.update_recurring_rule(uuid, public.transaction_type, bigint, uuid,
    public.recurring_freq, date, uuid, uuid, text, integer, smallint, date),
  public.set_recurring_rule_active(uuid, boolean),
  public.delete_recurring_rule(uuid)
  to authenticated;

-- 18:35 UTC is 00:05 in Asia/Kolkata. Other vault timezones are still correct,
-- only later in their day. A missed run is backfilled by the next one.
create extension if not exists pg_cron;
select cron.schedule(
  'generate-recurring', '35 18 * * *', 'select private.generate_due_recurring()');
