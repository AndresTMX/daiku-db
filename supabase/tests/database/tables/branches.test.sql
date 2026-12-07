-- Branches, memberships and has_branch_access. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(23);
\ir ../_support/fixtures.inc

-- Test branches use fixed ids; the seeded branch (punto-sao-paulo) is left alone and filtered out of the counts.
insert into public.branches (id, code, name) values
  ('00000000-0000-0000-0000-00000000b001', 'test-a', 'Test A'),
  ('00000000-0000-0000-0000-00000000b002', 'test-b', 'Test B');
insert into public.role_permissions (role, module, action) values ('reader', 'branches', 'read');
--   u(2) reader  (branches:read, users:read) member of A
--   u(3) basic   (no grants)                 member of A
--   u(6) multi   (reader + writer)           member of B
insert into public.user_branches (user_id, branch_id) values
  (pg_temp.u(2), '00000000-0000-0000-0000-00000000b001'),
  (pg_temp.u(3), '00000000-0000-0000-0000-00000000b001'),
  (pg_temp.u(6), '00000000-0000-0000-0000-00000000b002');

select is((select count(*) from public.branches where code = 'punto-sao-paulo' and active), 1::bigint,
  'the initial branch Punto Sao Paulo exists and is active');

-- has_branch_access ------------------------------------------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.has_branch_access('00000000-0000-0000-0000-00000000b001')$$),
  'true', 'admin reaches branch A without membership');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.has_branch_access('00000000-0000-0000-0000-00000000b002')$$),
  'true', 'admin reaches branch B without membership');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select public.has_branch_access('00000000-0000-0000-0000-00000000b001')$$),
  'true', 'a member reaches their branch');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select public.has_branch_access('00000000-0000-0000-0000-00000000b002')$$),
  'false', 'a member does not reach another branch');
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select public.has_branch_access('00000000-0000-0000-0000-00000000b001')$$),
  'true', 'membership alone gives branch access: permissions are a separate question');
select is(pg_temp.run('authenticated', pg_temp.u(4), 'aal1', $$select public.has_branch_access('00000000-0000-0000-0000-00000000b001')$$),
  'false', 'a suspended admin has no branch access (ban read live)');
select is(pg_temp.run('authenticated', pg_temp.u(5), 'aal1', $$select public.has_branch_access('00000000-0000-0000-0000-00000000b001')$$),
  'false', 'a user without role or membership has no branch access');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.has_branch_access(null)$$),
  'false', 'a null branch is never accessible, not even to admin');
select matches(pg_temp.run('anon', null, 'aal1', $$select public.has_branch_access('00000000-0000-0000-0000-00000000b001')$$),
  '^ERR:42501:', 'anon cannot execute has_branch_access');

-- RLS on branches ---------------------------------------------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.branches where code like 'test-%'$$),
  '1', 'with branches:read a member sees only their branch');
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.branches where code like 'test-%'$$),
  '0', 'a member without branches:read sees no branch');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select count(*) from public.branches where code like 'test-%'$$),
  '2', 'admin sees every branch');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  with r as (update public.branches set name = 'Hack' where code = 'test-a' returning 1) select count(*) from r$$),
  '0', 'branches:read cannot update a branch');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  with r as (update public.branches set name = 'Renamed' where code = 'test-a' returning 1) select count(*) from r$$),
  '1', 'branches:manage (admin) can update a branch');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  insert into public.branches (code, name) values ('test-c', 'C')$$),
  '^ERR:42501:', 'clients cannot create branches, not even an admin');

-- RLS on user_branches ----------------------------------------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$
  select count(*) from public.user_branches where branch_id::text like '00000000-0000-0000-0000-00000000b0%'$$),
  '1', 'without users:read a user sees only their own memberships');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select count(*) from public.user_branches where branch_id::text like '00000000-0000-0000-0000-00000000b0%'$$),
  '3', 'with users:read a user sees every membership');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  insert into public.user_branches (user_id, branch_id) values ('00000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-00000000b001')$$),
  '^ERR:42501:', 'clients cannot create memberships, not even an admin');

-- Constraints (run as the test owner) -------------------------------------------------------------------------------------
select throws_ok($$delete from public.branches where code = 'test-a'$$,
  '23503', null, 'a branch with members cannot be deleted silently');
select throws_ok($$insert into public.branches (code, name) values ('Bad Code', 'X')$$,
  '23514', null, 'the branch code must be lowercase, digits, underscore or hyphen');
select throws_ok($$insert into public.branches (code, name) values ('test-b', 'Dup')$$,
  '23505', null, 'the branch code is unique');

delete from auth.users where id = pg_temp.u(3);
select ok(not exists (select 1 from public.user_branches where user_id = pg_temp.u(3)),
  'deleting the account removes its memberships');

select * from finish();
rollback;
