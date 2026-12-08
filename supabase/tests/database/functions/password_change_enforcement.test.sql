-- Forced password change enforced by the gate + session revocation. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(8);
\ir ../_support/fixtures.inc

-- Baseline: the reader has users:read.
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select public.check_permission('users', 'read')$$), 'true',
  'baseline: the reader has users:read');

-- With the flag the gate denies everything, even an admin, and my_permissions comes back empty.
update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"must_change_password": true}' where id = pg_temp.u(2);
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select public.check_permission('users', 'read')$$), 'false',
  'an account that must change its password is denied');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.my_permissions()$$), '0',
  'and my_permissions() is empty');
select matches(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.list_users()$$), '^ERR:42501:',
  'so an RPC behind the gate answers permission_denied');

update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"must_change_password": true}' where id = pg_temp.u(1);
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.check_permission('users', 'manage')$$), 'false',
  'the admin role does not bypass the flag');

update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"must_change_password": false}' where id = pg_temp.u(2);
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select public.check_permission('users', 'read')$$), 'true',
  'clearing the flag restores access');

-- Session revocation: all of them, or all except one.
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('11111111-1111-1111-1111-111111111111', pg_temp.u(3), now(), now()),
  ('22222222-2222-2222-2222-222222222222', pg_temp.u(3), now(), now()),
  ('33333333-3333-3333-3333-333333333333', pg_temp.u(3), now(), now());
select is(public._revoke_user_sessions(pg_temp.u(3), '22222222-2222-2222-2222-222222222222'), 2,
  'revokes every session except the one that is kept');
select is(public._revoke_user_sessions(pg_temp.u(3)), 1, 'without an exception it revokes the rest');

select * from finish();
rollback;
