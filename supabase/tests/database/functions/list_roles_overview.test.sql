-- list_roles_overview: roles screen (read-only). Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(5);
\ir ../_support/fixtures.inc

select matches(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.list_roles_overview()$$),
  '^ERR:42501:', 'denied without roles:read');
select matches(pg_temp.run('anon', null, 'aal1', $$select count(*) from public.list_roles_overview()$$),
  '^ERR:42501:', 'anon cannot execute it');

insert into public.roles (name, description) values ('test_rol', 'Rol de prueba');
insert into public.role_permissions (role, module, action) values ('test_rol', 'clients', 'read');
insert into public.user_roles (user_id, role) values (pg_temp.u(3), 'test_rol');

select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select user_count || ':' || jsonb_array_length(permissions) || ':' || full_access
  from public.list_roles_overview() where name = 'test_rol'$$),
  '1:1:false', 'a custom role reports its users and its own grants');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select full_access || ':' || jsonb_array_length(permissions)
  from public.list_roles_overview() where name = 'admin'$$),
  (select 'true:' || ((select count(*) from public.modules) * (select count(*) from public.actions))), 'admin is full access with every module/action of the catalog');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select name from public.list_roles_overview() limit 1$$),
  'admin', 'admin is listed first');

select * from finish();
rollback;
