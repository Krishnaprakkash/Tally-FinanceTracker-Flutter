-- Tables for PLAN.md section 3.
--
-- Money is integer paise (*_minor). Ids are client-generated UUIDs for synced
-- tables; the defaults only serve server-created rows.
-- Constraints are named because the pgTAP tests assert on the names.
--
-- RLS is enabled here with no policies and no grants, so the API roles can reach
-- nothing until the next migration grants access (session 1.2).

create type public.member_role      as enum ('admin', 'member');
create type public.invite_kind      as enum ('join', 'relink');
create type public.account_type     as enum ('bank', 'cash', 'credit_card', 'investment');
create type public.category_kind    as enum ('expense', 'income');
create type public.transaction_type as enum ('expense', 'income', 'transfer', 'refund');
-- bi-weekly = weekly with interval_n 2; "every N days" = daily with interval_n N.
create type public.recurring_freq   as enum ('daily', 'weekly', 'monthly', 'yearly');

create table public.vaults (
  id         uuid        primary key default gen_random_uuid(),
  name       text        not null,
  currency   text        not null default 'INR',
  timezone   text        not null default 'Asia/Kolkata',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint vaults_name_not_blank check (btrim(name) <> ''),
  constraint vaults_currency_inr   check (currency = 'INR')
);

create table public.members (
  id           uuid               primary key default gen_random_uuid(),
  vault_id     uuid               not null,
  -- Null once a member has no device. UNIQUE enforces one member per device.
  auth_uid     uuid,
  display_name text               not null,
  role         public.member_role not null default 'member',
  active       boolean            not null default true,
  created_at   timestamptz        not null default now(),
  updated_at   timestamptz        not null default now(),
  constraint members_auth_uid_key      unique (auth_uid),
  constraint members_vault_id_id_key   unique (vault_id, id),
  constraint members_vault_fk          foreign key (vault_id) references public.vaults (id),
  constraint members_name_not_blank    check (btrim(display_name) <> '')
);

create table public.invite_codes (
  code_hash  text               primary key,
  vault_id   uuid               not null,
  kind       public.invite_kind not null,
  member_id  uuid,
  expires_at timestamptz        not null,
  used_at    timestamptz,
  revoked    boolean            not null default false,
  created_at timestamptz        not null default now(),
  constraint invite_codes_vault_fk  foreign key (vault_id) references public.vaults (id),
  constraint invite_codes_member_fk foreign key (vault_id, member_id)
    references public.members (vault_id, id),
  -- A re-link code is bound to a member; a join code is not.
  constraint invite_codes_member_matches_kind check ((kind = 'relink') = (member_id is not null))
);

create table public.accounts (
  id                    uuid                primary key default gen_random_uuid(),
  vault_id              uuid                not null,
  owner_member_id       uuid                not null,
  name                  text                not null,
  type                  public.account_type not null,
  opening_balance_minor bigint              not null default 0,
  credit_limit_minor    bigint,
  closed                boolean             not null default false,
  client_modified_at    timestamptz         not null default now(),
  updated_at            timestamptz         not null default now(),
  deleted_at            timestamptz,
  constraint accounts_vault_id_id_key unique (vault_id, id),
  constraint accounts_vault_fk        foreign key (vault_id) references public.vaults (id),
  constraint accounts_owner_fk        foreign key (vault_id, owner_member_id)
    references public.members (vault_id, id),
  constraint accounts_name_not_blank  check (btrim(name) <> ''),
  -- For a credit card this is the outstanding amount.
  constraint accounts_opening_balance_not_negative check (opening_balance_minor >= 0),
  constraint accounts_credit_limit_positive        check (credit_limit_minor > 0),
  constraint accounts_credit_limit_cards_only
    check (credit_limit_minor is null or type = 'credit_card')
);

create table public.categories (
  id                 uuid                 primary key default gen_random_uuid(),
  vault_id           uuid                 not null,
  name               text                 not null,
  kind               public.category_kind not null,
  icon               text                 not null,
  color              text                 not null,
  closed             boolean              not null default false,
  client_modified_at timestamptz          not null default now(),
  updated_at         timestamptz          not null default now(),
  deleted_at         timestamptz,
  constraint categories_vault_id_id_key      unique (vault_id, id),
  -- Target for the kind-checking foreign keys on transactions, rules and budgets.
  constraint categories_vault_id_id_kind_key unique (vault_id, id, kind),
  constraint categories_vault_fk             foreign key (vault_id) references public.vaults (id),
  constraint categories_name_not_blank       check (btrim(name) <> ''),
  constraint categories_icon_not_blank       check (btrim(icon) <> ''),
  constraint categories_color_hex            check (color ~ '^#[0-9A-Fa-f]{6}$')
);

-- The template is stored as columns, not jsonb, so that foreign keys and the
-- close-blocking trigger can see which accounts and categories a rule uses.
create table public.recurring_rules (
  id             uuid                    primary key default gen_random_uuid(),
  vault_id       uuid                    not null,
  type           public.transaction_type not null,
  amount_minor   bigint                  not null,
  account_id     uuid                    not null,
  to_account_id  uuid,
  category_id    uuid,
  category_kind  public.category_kind    generated always as (
    case type
      when 'income'  then 'income'::public.category_kind
      when 'expense' then 'expense'::public.category_kind
      when 'refund'  then 'expense'::public.category_kind
    end
  ) stored,
  note           text,
  created_by     uuid                    not null,
  freq           public.recurring_freq   not null,
  interval_n     integer                 not null default 1,
  day_of_month   smallint,
  start_on       date                    not null,
  end_on         date,
  next_run_on    date                    not null,
  active         boolean                 not null default true,
  updated_at     timestamptz             not null default now(),
  deleted_at     timestamptz,
  constraint recurring_rules_vault_id_id_key unique (vault_id, id),
  constraint recurring_rules_vault_fk        foreign key (vault_id) references public.vaults (id),
  constraint recurring_rules_account_fk      foreign key (vault_id, account_id)
    references public.accounts (vault_id, id),
  constraint recurring_rules_to_account_fk   foreign key (vault_id, to_account_id)
    references public.accounts (vault_id, id),
  constraint recurring_rules_category_fk     foreign key (vault_id, category_id, category_kind)
    references public.categories (vault_id, id, kind),
  constraint recurring_rules_created_by_fk   foreign key (vault_id, created_by)
    references public.members (vault_id, id),
  constraint recurring_rules_amount_positive check (amount_minor > 0),
  constraint recurring_rules_shape check (
    case when type = 'transfer'
      then to_account_id is not null and to_account_id <> account_id and category_id is null
      else to_account_id is null and category_id is not null
    end
  ),
  constraint recurring_rules_interval_positive check (interval_n >= 1),
  constraint recurring_rules_day_of_month_range check (day_of_month between 1 and 31),
  constraint recurring_rules_day_of_month_monthly_only
    check ((freq = 'monthly') = (day_of_month is not null)),
  constraint recurring_rules_end_after_start  check (end_on >= start_on),
  constraint recurring_rules_next_after_start check (next_run_on >= start_on)
);

create table public.transactions (
  id                 uuid                    primary key default gen_random_uuid(),
  vault_id           uuid                    not null,
  account_id         uuid                    not null,
  to_account_id      uuid,
  type               public.transaction_type not null,
  amount_minor       bigint                  not null,
  category_id        uuid,
  -- Server-only helper: lets a foreign key check that the category's kind fits
  -- the transaction type. Clients never write it.
  category_kind      public.category_kind    generated always as (
    case type
      when 'income'  then 'income'::public.category_kind
      when 'expense' then 'expense'::public.category_kind
      when 'refund'  then 'expense'::public.category_kind
    end
  ) stored,
  note               text,
  occurred_on        date                    not null,
  created_by         uuid                    not null,
  recurring_rule_id  uuid,
  occurrence_date    date,
  client_modified_at timestamptz             not null default now(),
  updated_at         timestamptz             not null default now(),
  deleted_at         timestamptz,
  constraint transactions_vault_id_id_key unique (vault_id, id),
  -- Soft-deleted rows stay in this index, so a deleted occurrence never returns.
  constraint transactions_occurrence_key  unique (recurring_rule_id, occurrence_date),
  constraint transactions_vault_fk        foreign key (vault_id) references public.vaults (id),
  constraint transactions_account_fk      foreign key (vault_id, account_id)
    references public.accounts (vault_id, id),
  constraint transactions_to_account_fk   foreign key (vault_id, to_account_id)
    references public.accounts (vault_id, id),
  constraint transactions_category_fk     foreign key (vault_id, category_id, category_kind)
    references public.categories (vault_id, id, kind),
  constraint transactions_created_by_fk   foreign key (vault_id, created_by)
    references public.members (vault_id, id),
  constraint transactions_rule_fk         foreign key (vault_id, recurring_rule_id)
    references public.recurring_rules (vault_id, id),
  constraint transactions_amount_positive check (amount_minor > 0),
  constraint transactions_shape check (
    case when type = 'transfer'
      then to_account_id is not null and to_account_id <> account_id and category_id is null
      else to_account_id is null and category_id is not null
    end
  ),
  constraint transactions_occurrence_pair
    check ((recurring_rule_id is null) = (occurrence_date is null))
);

create table public.budgets (
  id                  uuid                 primary key default gen_random_uuid(),
  vault_id            uuid                 not null,
  category_id         uuid                 not null,
  -- Server-only helper: budgets are for expense categories.
  category_kind       public.category_kind generated always as ('expense'::public.category_kind) stored,
  monthly_limit_minor bigint               not null,
  client_modified_at  timestamptz          not null default now(),
  updated_at          timestamptz          not null default now(),
  deleted_at          timestamptz,
  constraint budgets_vault_id_id_key unique (vault_id, id),
  constraint budgets_vault_fk        foreign key (vault_id) references public.vaults (id),
  constraint budgets_category_fk     foreign key (vault_id, category_id, category_kind)
    references public.categories (vault_id, id, kind),
  constraint budgets_limit_positive  check (monthly_limit_minor > 0)
);

create unique index budgets_one_live_per_category
  on public.budgets (vault_id, category_id) where deleted_at is null;

-- Pull cursor.
create index members_vault_updated_idx         on public.members (vault_id, updated_at);
create index accounts_vault_updated_idx        on public.accounts (vault_id, updated_at);
create index categories_vault_updated_idx      on public.categories (vault_id, updated_at);
create index transactions_vault_updated_idx    on public.transactions (vault_id, updated_at);
create index budgets_vault_updated_idx         on public.budgets (vault_id, updated_at);
create index recurring_rules_vault_updated_idx on public.recurring_rules (vault_id, updated_at);

-- "Does this account/category have transactions?" (delete-if-empty, else close).
create index transactions_account_idx    on public.transactions (vault_id, account_id);
create index transactions_to_account_idx on public.transactions (vault_id, to_account_id);
create index transactions_category_idx   on public.transactions (vault_id, category_id);

alter table public.vaults          enable row level security;
alter table public.members         enable row level security;
alter table public.invite_codes    enable row level security;
alter table public.accounts        enable row level security;
alter table public.categories      enable row level security;
alter table public.recurring_rules enable row level security;
alter table public.transactions    enable row level security;
alter table public.budgets         enable row level security;

-- Supabase's default privileges still hand the API roles TRUNCATE, REFERENCES and
-- TRIGGER on new tables. Start from nothing.
revoke all on table
  public.vaults, public.members, public.invite_codes, public.accounts,
  public.categories, public.recurring_rules, public.transactions, public.budgets
  from anon, authenticated;
