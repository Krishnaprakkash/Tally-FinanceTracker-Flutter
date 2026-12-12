-- Lets an account be left out of the totals on the Home screen. Balances
-- themselves are unaffected. App versions that don't send these columns keep
-- whatever is stored.

alter table public.accounts
  add column in_balance boolean not null default true,  -- the owner's balance
  add column in_savings boolean not null default true;  -- the joint savings total
