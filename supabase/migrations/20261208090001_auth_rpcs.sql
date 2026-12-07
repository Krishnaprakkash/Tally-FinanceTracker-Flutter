-- Auth and member RPCs.
--
-- Admin RPCs and create_vault raise on failure; the message is a stable key the
-- app matches on: not_signed_in, not_admin, vault_exists, member_not_found,
-- code_not_found, last_admin.
--
-- The redeem RPCs instead RETURN {"status": ...}, because raising would roll back
-- the recorded attempt that rate limiting counts. Statuses: ok, invalid_code,
-- rate_limited, already_member.

create table private.redeem_attempts (
  auth_uid     uuid        not null,
  attempted_at timestamptz not null default now()
);
create index redeem_attempts_attempted_idx on private.redeem_attempts (attempted_at);
alter table private.redeem_attempts enable row level security;
revoke all on table private.redeem_attempts from public, anon, authenticated;

-- Serialises every membership change until commit, so two admins cannot demote
-- each other and a code cannot be redeemed twice.
create function private.lock_membership()
returns void
language sql
set search_path = ''
as $$
  select pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('membership'));
$$;

create function private.require_uid()
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  return uid;
end;
$$;

-- Locks first, so the role is read after any competing change has committed.
create function private.require_admin()
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  uid uuid := private.require_uid();
  v_vault uuid;
begin
  perform private.lock_membership();
  select vault_id into v_vault from public.members
  where auth_uid = uid and active and role = 'admin';
  if v_vault is null then
    raise exception 'not_admin' using errcode = '42501';
  end if;
  return v_vault;
end;
$$;

-- Case, spaces and dashes in a typed code do not matter.
create function private.hash_code(p_code text)
returns text
language sql
immutable
set search_path = ''
as $$
  select pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    pg_catalog.regexp_replace(pg_catalog.upper(p_code), '[^A-Z0-9]', '', 'g'),
    'UTF8')), 'hex');
$$;

-- 8 characters without I, O, 0 or 1. 32 symbols, so a byte maps without bias.
create function private.issue_code(p_vault uuid, p_kind public.invite_kind, p_member uuid)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  bytes bytea := extensions.gen_random_bytes(8);
  v_code text := '';
  v_expires timestamptz := now() + interval '24 hours';
begin
  for i in 0..7 loop
    v_code := v_code || substr(alphabet, get_byte(bytes, i) % 32 + 1, 1);
  end loop;

  insert into public.invite_codes (code_hash, vault_id, kind, member_id, expires_at)
  values (private.hash_code(v_code), p_vault, p_kind, p_member, v_expires);

  return jsonb_build_object(
    'code', v_code, 'code_hash', private.hash_code(v_code), 'expires_at', v_expires);
end;
$$;

-- 5 failures per device and 100 overall, since anonymous users are free to make.
create function private.redeem_limited(p_uid uuid)
returns boolean
language plpgsql
set search_path = ''
as $$
begin
  delete from private.redeem_attempts where attempted_at < now() - interval '1 hour';
  return (select count(*) from private.redeem_attempts
          where auth_uid = p_uid and attempted_at > now() - interval '15 minutes') >= 5
      or (select count(*) from private.redeem_attempts) >= 100;
end;
$$;

-- Server-created rows carry client_modified_at = epoch, so any edit from a phone
-- wins even if that phone's clock is behind the server's.
create function private.create_cash_account(p_vault uuid, p_member uuid, p_name text)
returns void
language sql
set search_path = ''
as $$
  insert into public.accounts (vault_id, owner_member_id, name, type, client_modified_at)
  values (p_vault, p_member, p_name || '''s Cash', 'cash', 'epoch');
$$;

create function public.create_vault(
  p_vault_name text, p_display_name text, p_timezone text default 'Asia/Kolkata')
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := private.require_uid();
  v_vault uuid;
  v_member uuid;
begin
  perform private.lock_membership();
  if exists (select 1 from public.vaults) then
    raise exception 'vault_exists';
  end if;

  insert into public.vaults (name, timezone)
  values (btrim(p_vault_name), p_timezone)
  returning id into v_vault;

  insert into public.members (vault_id, auth_uid, display_name, role)
  values (v_vault, uid, btrim(p_display_name), 'admin')
  returning id into v_member;

  perform private.create_cash_account(v_vault, v_member, btrim(p_display_name));

  -- icon is a Material icon name; the app maps it to an IconData.
  insert into public.categories (vault_id, name, kind, icon, color, client_modified_at)
  select v_vault, c.name, c.kind::public.category_kind, c.icon, c.color, 'epoch'
  from (values
    ('Food & Dining',          'expense', 'restaurant',      '#E4572E'),
    ('Groceries & Household',  'expense', 'shopping_basket', '#4C9F38'),
    ('Clothing',               'expense', 'checkroom',       '#8E5AA8'),
    ('Transport & Fuel',       'expense', 'directions_car',  '#2D7DD2'),
    ('Bills & Utilities',      'expense', 'receipt_long',    '#F2A900'),
    ('Rent & Housing',         'expense', 'home',            '#8C6D46'),
    ('Health',                 'expense', 'medical_services','#D7263D'),
    ('Education',              'expense', 'school',          '#3F51B5'),
    ('Entertainment',          'expense', 'movie',           '#C2185B'),
    ('Shopping',               'expense', 'shopping_bag',    '#00897B'),
    ('Travel',                 'expense', 'flight',          '#0097A7'),
    ('Gifts & Donations',      'expense', 'redeem',          '#EC6F9E'),
    ('EMI & Loans',            'expense', 'account_balance', '#5D4037'),
    ('Insurance',              'expense', 'shield',          '#546E7A'),
    ('Personal Care',          'expense', 'spa',             '#7CB342'),
    ('Miscellaneous',          'expense', 'category',        '#757575'),
    ('Salary',                 'income',  'payments',        '#2E7D32'),
    ('Business',               'income',  'storefront',      '#1565C0'),
    ('Interest & Dividends',   'income',  'savings',         '#F9A825'),
    ('Gifts Received',         'income',  'redeem',          '#AD1457'),
    ('Other Income',           'income',  'attach_money',    '#607D8B')
  ) as c (name, kind, icon, color);

  return jsonb_build_object('vault_id', v_vault, 'member_id', v_member);
end;
$$;

create function public.create_invite()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_vault uuid := private.require_admin();
begin
  return private.issue_code(v_vault, 'join', null);
end;
$$;

-- A member has at most one live re-link code.
create function public.create_relink_code(p_member_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_vault uuid := private.require_admin();
begin
  if not exists (select 1 from public.members
                 where id = p_member_id and vault_id = v_vault and active) then
    raise exception 'member_not_found';
  end if;

  update public.invite_codes set revoked = true
  where vault_id = v_vault and member_id = p_member_id and used_at is null;

  return private.issue_code(v_vault, 'relink', p_member_id);
end;
$$;

create function public.revoke_invite(p_code_hash text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_vault uuid := private.require_admin();
begin
  update public.invite_codes set revoked = true
  where code_hash = p_code_hash and vault_id = v_vault and used_at is null;
  if not found then
    raise exception 'code_not_found';
  end if;
end;
$$;

create function public.redeem_invite(p_code text, p_display_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := private.require_uid();
  v_vault uuid;
  v_member uuid;
begin
  perform private.lock_membership();
  if exists (select 1 from public.members where auth_uid = uid) then
    return jsonb_build_object('status', 'already_member');
  end if;
  if private.redeem_limited(uid) then
    return jsonb_build_object('status', 'rate_limited');
  end if;

  update public.invite_codes set used_at = now()
  where code_hash = private.hash_code(p_code) and kind = 'join'
    and used_at is null and not revoked and expires_at > now()
  returning vault_id into v_vault;

  if v_vault is null then
    insert into private.redeem_attempts (auth_uid) values (uid);
    return jsonb_build_object('status', 'invalid_code');
  end if;

  -- A blank name fails the CHECK and rolls back, leaving the code unused.
  insert into public.members (vault_id, auth_uid, display_name)
  values (v_vault, uid, btrim(p_display_name))
  returning id into v_member;

  perform private.create_cash_account(v_vault, v_member, btrim(p_display_name));

  return jsonb_build_object('status', 'ok', 'vault_id', v_vault, 'member_id', v_member);
end;
$$;

-- Moves a member to this device; the old auth uid no longer matches any row.
create function public.redeem_relink(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := private.require_uid();
  v_vault uuid;
  v_member uuid;
begin
  perform private.lock_membership();
  if exists (select 1 from public.members where auth_uid = uid) then
    return jsonb_build_object('status', 'already_member');
  end if;
  if private.redeem_limited(uid) then
    return jsonb_build_object('status', 'rate_limited');
  end if;

  update public.invite_codes set used_at = now()
  where code_hash = private.hash_code(p_code) and kind = 'relink'
    and used_at is null and not revoked and expires_at > now()
  returning vault_id, member_id into v_vault, v_member;

  if v_member is null then
    insert into private.redeem_attempts (auth_uid) values (uid);
    return jsonb_build_object('status', 'invalid_code');
  end if;

  -- remove_member revokes a member's codes, so the member here is active.
  update public.members set auth_uid = uid where id = v_member;

  return jsonb_build_object('status', 'ok', 'vault_id', v_vault, 'member_id', v_member);
end;
$$;

create function public.set_member_role(p_member_id uuid, p_role public.member_role)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_vault uuid := private.require_admin();
  v_role public.member_role;
begin
  select role into v_role from public.members
  where id = p_member_id and vault_id = v_vault and active;
  if v_role is null then
    raise exception 'member_not_found';
  end if;

  if v_role = 'admin' and p_role <> 'admin' and
     (select count(*) from public.members
      where vault_id = v_vault and active and role = 'admin') = 1 then
    raise exception 'last_admin';
  end if;

  update public.members set role = p_role where id = p_member_id;
end;
$$;

-- Keeps the member row and its data. Clearing auth_uid lets the same phone join
-- again later with a new invite.
create function public.remove_member(p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_vault uuid := private.require_admin();
  v_role public.member_role;
begin
  select role into v_role from public.members
  where id = p_member_id and vault_id = v_vault and active;
  if v_role is null then
    raise exception 'member_not_found';
  end if;

  if v_role = 'admin' and
     (select count(*) from public.members
      where vault_id = v_vault and active and role = 'admin') = 1 then
    raise exception 'last_admin';
  end if;

  update public.invite_codes set revoked = true
  where vault_id = v_vault and member_id = p_member_id and used_at is null;

  update public.members set active = false, auth_uid = null where id = p_member_id;
end;
$$;

-- The private helpers run only inside the definer functions above.
revoke all on function
  private.lock_membership(),
  private.require_uid(),
  private.require_admin(),
  private.hash_code(text),
  private.issue_code(uuid, public.invite_kind, uuid),
  private.redeem_limited(uuid),
  private.create_cash_account(uuid, uuid, text)
  from public, anon, authenticated;

-- Anonymous sign-in gives the authenticated role, so anon needs none of these.
revoke all on function
  public.create_vault(text, text, text),
  public.create_invite(),
  public.create_relink_code(uuid),
  public.revoke_invite(text),
  public.redeem_invite(text, text),
  public.redeem_relink(text),
  public.set_member_role(uuid, public.member_role),
  public.remove_member(uuid)
  from public, anon, authenticated;
grant execute on function
  public.create_vault(text, text, text),
  public.create_invite(),
  public.create_relink_code(uuid),
  public.revoke_invite(text),
  public.redeem_invite(text, text),
  public.redeem_relink(text),
  public.set_member_role(uuid, public.member_role),
  public.remove_member(uuid)
  to authenticated;
