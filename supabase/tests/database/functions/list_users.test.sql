-- list_users: account listing joined with auth.users. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(9);
\ir ../_support/fixtures.inc

select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.list_users()$$),
  'ERR:42501:permission_denied', 'denied without users:read');
select is(pg_temp.run('authenticated', pg_temp.u(4), 'aal1', $$select count(*) from public.list_users()$$),
  'ERR:42501:permission_denied', 'a suspended admin is denied (ban read live)');
select matches(pg_temp.run('anon', null, 'aal1', $$select count(*) from public.list_users()$$),
  '^ERR:42501:', 'anon cannot execute it');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.list_users()$$),
  (select count(*)::text from auth.users where deleted_at is null), 'returns every account');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select count(*) from public.list_users() where email = 'norole@test.local' and roles = '{}' and first_name is null$$),
  '1', 'an account without profile or roles is still listed');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select count(*) from public.list_users() where email = 'banned@test.local' and suspended$$),
  '1', 'the suspended flag is shown');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select roles::text from public.list_users() where email = 'multi@test.local'$$),
  '{reader,writer}', 'roles are listed as an array');

select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select branches::text from public.list_users() where email = 'multi@test.local'$$), '[]', 'branches is an empty array when the account has none');
update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"must_change_password": true}' where id = pg_temp.u(3);
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select count(*) from public.list_users() where email = 'basic@test.local' and must_change_password$$), '1', 'the pending password change is shown');

select * from finish();
rollback;
