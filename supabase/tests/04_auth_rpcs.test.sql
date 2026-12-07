-- Invite, re-link and member admin RPCs.
begin;
set local search_path = public, extensions;
select no_plan();
\ir _fixtures.psql
\ir _impersonate.psql

\set admin  '''a9000000-0000-4000-8000-000000000001'''
\set joiner '''c9000000-0000-4000-8000-000000000001'''
\set other  '''c9000000-0000-4000-8000-000000000002'''
\set phone2 '''c9000000-0000-4000-8000-000000000003'''
\set spam   '''c9000000-0000-4000-8000-000000000004'''

-- Join.
select pg_temp.act_as(:admin);
select create_invite() ->> 'code' as code \gset
select ok(:'code' ~ '^[A-HJ-NP-Z2-9]{8}$', 'code is 8 unambiguous characters');
select is((select count(*) from invite_codes where code_hash = :'code'), 0::bigint,
  'code is not stored in clear');

select pg_temp.act_as(:joiner);
select throws_ok(format($$select redeem_invite(%L, '  ')$$, :'code'), '23514', null,
  'blank name is rejected');
-- Typed in lower case with a dash.
select redeem_invite(lower(left(:'code', 4) || '-' || right(:'code', 4)), 'Joiner') as r \gset
select is(:'r'::jsonb ->> 'status', 'ok', 'code redeems');
select :'r'::jsonb ->> 'member_id' as joiner_id \gset
select is((select role::text from members where id = :'joiner_id'), 'member', 'joins as a member');
select is((select count(*) from accounts where owner_member_id = :'joiner_id' and type = 'cash'),
  1::bigint, 'joiner gets a cash account');
select is(redeem_invite(:'code', 'Again') ->> 'status', 'already_member',
  'a member cannot redeem again');
select throws_ok('select create_invite()', '42501', 'not_admin', 'non-admin cannot invite');
select throws_ok(format('select create_relink_code(%L)', :'joiner_id'), '42501', 'not_admin',
  'non-admin cannot issue re-link codes');
select throws_ok(format($$select set_member_role(%L, 'admin')$$, :'joiner_id'), '42501', 'not_admin',
  'non-admin cannot promote');
select throws_ok(format('select remove_member(%L)', :'joiner_id'), '42501', 'not_admin',
  'non-admin cannot remove');

-- Used, expired and revoked codes.
select pg_temp.act_as(:other);
select is(redeem_invite(:'code', 'Other') ->> 'status', 'invalid_code', 'used code fails');

select pg_temp.act_as(:admin);
select create_invite() as r \gset
select :'r'::jsonb ->> 'code' as expired \gset
reset role;
update invite_codes set expires_at = now() - interval '1 second'
where code_hash = :'r'::jsonb ->> 'code_hash';
select pg_temp.act_as(:other);
select is(redeem_invite(:'expired', 'Other') ->> 'status', 'invalid_code', 'expired code fails');

select pg_temp.act_as(:admin);
select create_invite() as r \gset
select :'r'::jsonb ->> 'code' as revoked \gset
select lives_ok(format('select revoke_invite(%L)', :'r'::jsonb ->> 'code_hash'), 'admin revokes');
select pg_temp.act_as(:other);
select is(redeem_invite(:'revoked', 'Other') ->> 'status', 'invalid_code', 'revoked code fails');

-- Admin RPCs stay inside the admin's vault.
select pg_temp.act_as('b9000000-0000-4000-8000-000000000001');
select throws_ok(format('select create_relink_code(%L)', :'joiner_id'), 'P0001', 'member_not_found',
  'cannot re-link another vault''s member');
select throws_ok(format($$select set_member_role(%L, 'admin')$$, :'joiner_id'), 'P0001',
  'member_not_found', 'cannot promote another vault''s member');
select throws_ok(format('select remove_member(%L)', :'joiner_id'), 'P0001', 'member_not_found',
  'cannot remove another vault''s member');
select throws_ok(format('select revoke_invite(%L)', :'r'::jsonb ->> 'code_hash'), 'P0001',
  'code_not_found', 'cannot revoke another vault''s code');

-- Re-link.
select pg_temp.act_as(:admin);
select create_relink_code(:'joiner_id') ->> 'code' as superseded \gset
select create_relink_code(:'joiner_id') ->> 'code' as relink \gset
select pg_temp.act_as(:phone2);
select is(redeem_relink(:'superseded') ->> 'status', 'invalid_code',
  'a new re-link code revokes the previous one');
select is(redeem_invite(:'relink', 'X') ->> 'status', 'invalid_code',
  're-link code cannot be used to join');
select is(redeem_relink(:'relink') ->> 'member_id', :'joiner_id', 're-link keeps the member');
select ok((select count(*) from vaults) = 1, 'new phone has access');
select pg_temp.act_as(:joiner);
select is((select count(*) from vaults), 0::bigint, 'old phone lost vault access');
select is((select count(*) from accounts), 0::bigint, 'old phone lost data access');
select is(redeem_relink(:'relink') ->> 'status', 'invalid_code', 're-link code is single use');

-- Last active admin.
select pg_temp.act_as(:admin);
select throws_ok(
  $$select set_member_role('a1000000-0000-4000-8000-000000000001', 'member')$$,
  'P0001', 'last_admin', 'last admin cannot be demoted');
select throws_ok(
  $$select remove_member('a1000000-0000-4000-8000-000000000001')$$,
  'P0001', 'last_admin', 'last admin cannot be removed');
select lives_ok(format($$select set_member_role(%L, 'admin')$$, :'joiner_id'), 'promote');
select lives_ok($$select set_member_role('a1000000-0000-4000-8000-000000000001', 'member')$$,
  'an admin can step down when another remains');
select pg_temp.act_as(:phone2);
select throws_ok(format('select remove_member(%L)', :'joiner_id'), 'P0001', 'last_admin',
  'the new sole admin is protected');

-- Removal.
select lives_ok($$select set_member_role('a1000000-0000-4000-8000-000000000001', 'admin')$$, 'restore');
select create_relink_code('a1000000-0000-4000-8000-000000000001') ->> 'code' as dead \gset
select lives_ok($$select remove_member('a1000000-0000-4000-8000-000000000001')$$, 'remove');
select is((select active from members where id = 'a1000000-0000-4000-8000-000000000001'), false,
  'removed member row is kept, inactive');
select is((select count(*) from accounts where owner_member_id = 'a1000000-0000-4000-8000-000000000001'),
  2::bigint, 'removed member''s accounts remain');
select throws_ok($$select create_relink_code('a1000000-0000-4000-8000-000000000001')$$,
  'P0001', 'member_not_found', 'no re-link code for a removed member');
select pg_temp.act_as(:admin);
select is((select count(*) from vaults), 0::bigint, 'removed member lost access');
select is(redeem_relink(:'dead') ->> 'status', 'invalid_code',
  'removal revokes pending re-link codes');

-- Rate limit.
select pg_temp.act_as(:phone2);
select create_invite() ->> 'code' as good \gset
select pg_temp.act_as(:spam);
select is(redeem_invite('WRONG', 'S') ->> 'status', 'invalid_code', 'attempt ' || n)
from generate_series(1, 5) as n;
select is(redeem_invite(:'good', 'S') ->> 'status', 'rate_limited', 'sixth attempt is blocked');

select * from finish();
rollback;
