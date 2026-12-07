-- Permission catalog and grant tables (roles, modules, actions, role_permissions, user_permissions, user_roles).
-- Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(3);
\ir ../_support/fixtures.inc

select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select count(*) from public.role_permissions$$),
  '^ERR:42501:', 'authenticated has no direct access to the grant tables');
select throws_ok($$insert into public.user_roles (user_id, role) values ('00000000-0000-0000-0000-000000000005', 'nope')$$,
  '23503', null, 'an unknown role is rejected');
select throws_ok($$delete from public.modules where name = 'users'$$,
  '23503', null, 'a module that still has grants cannot be deleted silently');

select * from finish();
rollback;
