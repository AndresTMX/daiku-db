-- user_directory: names (never emails) of the accounts, for showing who wrote or is assigned something.
-- Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(9);
\ir ../_support/fixtures.inc

-- reader (u2) gets clients:read; basic (u3) has nothing; u4 is a suspended admin.
insert into public.role_permissions (role, module, action) values ('reader', 'clients', 'read');
-- Only an account that accepted its invitation can take work; the fixtures are created unconfirmed.
update auth.users set email_confirmed_at = now() where id in (pg_temp.u(1), pg_temp.u(2));

select matches(pg_temp.run('anon', null, 'aal1', $$select count(*) from public.user_directory()$$),
  '^ERR:42501:', 'anon cannot execute it');
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.user_directory()$$),
  'ERR:42501:permission_denied', 'denied without clients:read');
select is(pg_temp.run('authenticated', pg_temp.u(4), 'aal1', $$select count(*) from public.user_directory()$$),
  'ERR:42501:permission_denied', 'a suspended admin is denied (ban read live)');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.user_directory()$$),
  (select count(*)::text from public.profiles p join auth.users u on u.id = p.user_id where u.deleted_at is null),
  'with clients:read it returns every profile');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select first_name || ' ' || last_name from public.user_directory() where user_id = '00000000-0000-0000-0000-000000000001'$$),
  'Ada Admin', 'it returns first and last name');
select ok(pg_get_function_result('public.user_directory()'::regprocedure) !~* 'email',
  'it never exposes emails');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select active::text from public.user_directory() where user_id = '00000000-0000-0000-0000-000000000002'$$),
  'true', 'a confirmed, not suspended account is active');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select active::text from public.user_directory() where user_id = '00000000-0000-0000-0000-000000000004'$$),
  'false', 'a suspended account is listed (its old comments keep their author) but not active');

update auth.users set deleted_at = now() where id = pg_temp.u(6);
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select count(*) from public.user_directory() where user_id = '00000000-0000-0000-0000-000000000006'$$),
  '0', 'a deleted account is not listed');

select * from finish();
rollback;
