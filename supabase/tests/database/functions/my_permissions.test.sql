-- my_permissions: the permission list the frontend uses to build the menu. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(6);
\ir ../_support/fixtures.inc

-- Expected sizes derive from the catalog, so adding a module does not break these tests.
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal2', $$select count(*) from public.my_permissions()$$),
  (select (count(*) * (select count(*) from public.actions))::text from public.modules),
  'admin with aal2 gets every module x every action');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select count(*) from public.my_permissions()$$),
  (select (count(*) * (select count(*) from public.actions))::text from public.modules where not requires_aal2),
  'the aal2 modules are hidden with aal1');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.my_permissions()$$),
  '1', 'reader gets only users:read');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$select count(*) from public.my_permissions()$$),
  '2', 'the union of both roles');
select is(pg_temp.run('authenticated', pg_temp.u(4), 'aal1', $$select count(*) from public.my_permissions()$$),
  '0', 'a suspended admin gets an empty list (ban read live)');
select matches(pg_temp.run('anon', null, 'aal1', $$select count(*) from public.my_permissions()$$),
  '^ERR:42501:', 'anon cannot execute it');

select * from finish();
rollback;
