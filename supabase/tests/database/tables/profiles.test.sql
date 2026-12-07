-- public.profiles: RLS policies, column grants, updated_at trigger, cascade. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(9);
\ir ../_support/fixtures.inc

select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.profiles$$),
  '1', 'without users:read a user sees only their own profile');
-- Counted over the fixture ids only: the local database may hold real accounts too.
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select count(*) from public.profiles where user_id::text like '00000000-0000-0000-0000-0000000000%'$$),
  '5', 'with users:read a user sees every profile');
select is(pg_temp.run('authenticated', pg_temp.u(5), 'aal1', $$select count(*) from public.profiles$$),
  '0', 'a user without profile sees none');

select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  with r as (update public.profiles set first_name = 'Hack' where user_id = '00000000-0000-0000-0000-000000000002' returning 1)
  select count(*) from r$$),
  '0', 'users:read cannot update, not even the own row');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  with r as (update public.profiles set first_name = 'Rita2' where user_id = '00000000-0000-0000-0000-000000000002' returning 1)
  select count(*) from r$$),
  '1', 'users:manage can update a profile');

insert into public.profiles (user_id, first_name, last_name, updated_at) values (pg_temp.u(5), 'P', 'Q', '2000-01-01');
update public.profiles set first_name = 'Z' where user_id = pg_temp.u(5);
select ok((select updated_at > '2000-01-01' from public.profiles where user_id = pg_temp.u(5)),
  'the updated_at trigger refreshes the timestamp');
delete from public.profiles where user_id = pg_temp.u(5);

select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  update public.profiles set user_id = '00000000-0000-0000-0000-000000000005' where user_id = '00000000-0000-0000-0000-000000000002'$$),
  '^ERR:42501:', 'only first_name and last_name are updatable');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  insert into public.profiles (user_id, first_name, last_name) values ('00000000-0000-0000-0000-000000000005', 'X', 'Y')$$),
  '^ERR:42501:', 'clients cannot insert profiles');

delete from auth.users where id = pg_temp.u(4);
select ok(not exists (select 1 from public.profiles where user_id = pg_temp.u(4))
  and not exists (select 1 from public.user_roles where user_id = pg_temp.u(4)),
  'deleting the account removes its profile and roles');

select * from finish();
rollback;
