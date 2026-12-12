-- The account form now edits the current balance, and the opening balance is
-- derived from it. Lowering a balance below what the transactions add up to
-- needs a negative opening balance.
alter table accounts drop constraint accounts_opening_balance_not_negative;
