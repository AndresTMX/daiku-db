-- check_permission and its private helpers. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(15);
\ir ../_support/fixtures.inc

select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.check_permission('users','read')$$),
  'true', 'admin has users:read');
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select public.check_permission('users','read')$$),
  'false', 'a role without grants is denied');
select is(pg_temp.run('authenticated', pg_temp.u(5), 'aal1', $$select public.check_permission('users','read')$$),
  'false', 'a user without role is denied');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select public.check_permission('users','read')$$),
  'true', 'role grant: reader can read users');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select public.check_permission('users','manage')$$),
  'false', 'role grant: reader cannot manage users');
select is(pg_temp.run('authenticated', pg_temp.u(4), 'aal1', $$select public.check_permission('users','read')$$),
  'false', 'a suspended admin is denied (ban read live, JWT still valid)');

insert into public.user_permissions (user_id, module, action) values (pg_temp.u(3), 'users', 'read');
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select public.check_permission('users','read')$$),
  'true', 'an individual grant works');
delete from public.user_permissions where user_id = pg_temp.u(3);

select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$select public.check_permission('users','read')$$),
  'true', 'several roles: grant of the first role (reader)');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$select public.check_permission('users','manage')$$),
  'true', 'several roles: grant of the second role (writer)');

select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.check_permission('usres','read')$$),
  'ERR:22023:unknown_module', 'an unknown module raises');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.check_permission('users','reed')$$),
  'ERR:22023:unknown_action', 'an unknown action raises');

select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.check_permission('secret','read')$$),
  'false', 'an aal2 module is denied with aal1, even to admin');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal2', $$select public.check_permission('secret','read')$$),
  'true', 'an aal2 module is allowed with aal2');

select matches(pg_temp.run('anon', null, 'aal1', $$select public.check_permission('users','read')$$),
  '^ERR:42501:', 'anon cannot call check_permission');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public._roles_of_user('00000000-0000-0000-0000-000000000001')$$),
  '^ERR:42501:', 'authenticated cannot call the private helpers');

select * from finish();
rollback;
