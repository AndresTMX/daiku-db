-- create_user_profile: server-side profile + roles creation (service_role only). Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(8);
\ir ../_support/fixtures.inc

select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.create_user_profile('00000000-0000-0000-0000-000000000005', 'X', 'Y', array['basic'])$$),
  '^ERR:42501:', 'authenticated cannot call it, not even an admin');
select ok(not exists (select 1 from public.profiles where user_id = pg_temp.u(5))
  and not exists (select 1 from public.user_roles where user_id = pg_temp.u(5)),
  'a denied call leaves no profile or roles behind');
select matches(pg_temp.run('anon', null, 'aal1', $$
  select public.create_user_profile('00000000-0000-0000-0000-000000000005', 'X', 'Y', array['basic'])$$),
  '^ERR:42501:', 'anon cannot call it');

select is(pg_temp.run('service_role', null, 'aal1', $$
  select 'ok' from (select public.create_user_profile('00000000-0000-0000-0000-000000000005', 'Nora', 'NoRole', array['basic'])) s$$),
  'ok', 'service_role can call it');
select is((select count(*) from public.user_roles where user_id = pg_temp.u(5)), 1::bigint,
  'it also created the role');
delete from public.profiles where user_id = pg_temp.u(5);
delete from public.user_roles where user_id = pg_temp.u(5);

select lives_ok($$select public.create_user_profile('00000000-0000-0000-0000-000000000005', 'D', 'D', array['basic', 'basic'])$$,
  'duplicate roles in the array are tolerated');
delete from public.profiles where user_id = pg_temp.u(5);
delete from public.user_roles where user_id = pg_temp.u(5);

select throws_ok($$select public.create_user_profile('00000000-0000-0000-0000-000000000005', 'X', 'Y', '{}'::text[])$$,
  '23514', 'roles_required', 'at least one role is required');
select throws_ok($$select public.create_user_profile('00000000-0000-0000-0000-000000000005', '  ', 'Y', array['basic'])$$,
  '23514', null, 'a blank name is rejected');

select * from finish();
rollback;
