-- Shared fixtures (needs helpers.inc). Included with \ir inside each test's transaction.
--   u(1) admin (role admin)                 u(4) suspended admin (banned_until in the future)
--   u(2) reader (role reader: users:read)   u(5) account without profile or roles
--   u(3) basic (role basic: no grants)      u(6) multi (roles reader + writer)
-- Roles: reader (users:read), writer (users:manage), basic (nothing). Module 'secret' requires aal2.
insert into auth.users (id, email, aud, role) values
  (pg_temp.u(1), 'admin@test.local',  'authenticated', 'authenticated'),
  (pg_temp.u(2), 'reader@test.local', 'authenticated', 'authenticated'),
  (pg_temp.u(3), 'basic@test.local',  'authenticated', 'authenticated'),
  (pg_temp.u(4), 'banned@test.local', 'authenticated', 'authenticated'),
  (pg_temp.u(5), 'norole@test.local', 'authenticated', 'authenticated'),
  (pg_temp.u(6), 'multi@test.local',  'authenticated', 'authenticated');
update auth.users set banned_until = now() + interval '1 day' where id = pg_temp.u(4);

insert into public.roles (name) values ('reader'), ('basic'), ('writer');
insert into public.role_permissions (role, module, action) values
  ('reader', 'users', 'read'),
  ('writer', 'users', 'manage');
insert into public.modules (name, requires_aal2) values ('secret', true);

select public.create_user_profile(pg_temp.u(1), 'Ada',  'Admin',  array['admin']);
select public.create_user_profile(pg_temp.u(2), 'Rita', 'Reader', array['reader']);
select public.create_user_profile(pg_temp.u(3), 'Beto', 'Basic',  array['basic']);
select public.create_user_profile(pg_temp.u(4), 'Bob',  'Banned', array['admin']);
select public.create_user_profile(pg_temp.u(6), 'Mara', 'Multi',  array['reader', 'writer']);
