-- list_roles: role catalog for admin screens. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(3);
\ir ../_support/fixtures.inc

select matches(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.list_roles()$$),
  '^ERR:42501:', 'denied without users:read');
select matches(pg_temp.run('anon', null, 'aal1', $$select count(*) from public.list_roles()$$),
  '^ERR:42501:', 'anon cannot execute it');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.list_roles()$$),
  (select count(*)::text from public.roles), 'users:read lists every role');

select * from finish();
rollback;
