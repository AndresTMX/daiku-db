-- Projects: create_prospect (atomic), branch-scoped RLS, agenda exclusion, grants. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(34);
\ir ../_support/fixtures.inc

-- u2 (reader role): projects:read through the role. u6 (reader + writer): read + manage, and clients:manage.
-- u7 below: projects:manage WITHOUT clients:manage (granted to u2 directly), to test the double check.
insert into public.role_permissions (role, module, action) values
  ('reader', 'projects', 'read'),
  ('writer', 'projects', 'manage'),
  ('writer', 'clients', 'manage');
insert into public.user_permissions (user_id, module, action) values (pg_temp.u(2), 'projects', 'manage');

insert into public.branches (id, code, name) values
  ('00000000-0000-0000-0000-0000000000b1', 'b1', 'Test Sucursal Uno'),
  ('00000000-0000-0000-0000-0000000000b2', 'b2', 'Test Sucursal Dos');
-- u6 works in branch 1; u2 only in branch 2.
insert into public.user_branches (user_id, branch_id) values
  (pg_temp.u(6), '00000000-0000-0000-0000-0000000000b1'),
  (pg_temp.u(2), '00000000-0000-0000-0000-0000000000b2');

insert into public.clients (id, kind, name) values
  ('00000000-0000-0000-0000-00000000c001', 'individual', 'Test Cliente Existente'),
  ('00000000-0000-0000-0000-00000000c002', 'company',    'Test Cliente Ajeno');
insert into public.client_addresses (id, client_id, label, street) values
  ('00000000-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-00000000c001', 'Obra', 'Calle Uno'),
  ('00000000-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-00000000c002', 'Obra', 'Calle Ajena');

-- Authorization --------------------------------------------------------------------------------------------------------
select matches(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$
  select public.create_prospect('{"branch_id":"00000000-0000-0000-0000-0000000000b1","name":"X","client":{"id":"00000000-0000-0000-0000-00000000c001"}}'::jsonb)$$),
  '^ERR:42501:', 'a user without grants cannot create a prospect');
select matches(pg_temp.run('anon', null, 'aal1', $$
  select public.create_prospect('{}'::jsonb)$$), '^ERR:42501:', 'anon cannot execute create_prospect');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.create_prospect('{"branch_id":"00000000-0000-0000-0000-0000000000b2","name":"X","client":{"id":"00000000-0000-0000-0000-00000000c001"}}'::jsonb)$$),
  '^ERR:42501:', 'creating in a branch the caller does not belong to is denied');
select matches(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select public.create_prospect('{"branch_id":"00000000-0000-0000-0000-0000000000b2","name":"X","client":{"name":"Test Nuevo Sin Permiso","kind":"individual"}}'::jsonb)$$),
  '^ERR:42501:', 'projects:manage alone cannot create a new client (clients:manage is also required)');
select is((select count(*) from public.clients where name = 'Test Nuevo Sin Permiso'), 0::bigint,
  'and the denied call left no client behind');

-- Full creation: new client + main contact + address + survey ----------------------------------------------------------
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', format($$
  select public.create_prospect('{
    "branch_id":"00000000-0000-0000-0000-0000000000b1","name":"  Test Cocina  ","description":"Remodelación",
    "client":{"name":"Test Cliente Nuevo","kind":"individual"},
    "main_contact":{"name":"Ana Test","phone":"55 1234 5678","email":"ana@example.com","relationship":"owner"},
    "address":{"label":"Obra","street":"Calle Prueba","exterior_number":"12","postal_code":"04000"},
    "survey":{"local_starts_at":"2026-12-10T10:00","minutes":60,"responsible_id":"%s","contact":{"main":true}}
  }'::jsonb)$$, pg_temp.u(6))), '^[0-9a-f-]{36}$', 'creates client, contact, address, project and visit in one call');
select is((select status_code from public.projects where name = 'Test Cocina'), 'visit_scheduled',
  'a prospect with a survey starts as visit_scheduled (name stored trimmed)');
select is((select count(*) from public.project_status_history h join public.projects p on p.id = h.project_id
  where p.name = 'Test Cocina' and h.from_code is null and h.to_code = 'visit_scheduled'), 1::bigint,
  'the first history row is written');
select is((select v.contact_id = c.id and v.address_id = p.address_id and v.responsible_id = pg_temp.u(6)
  from public.project_visits v join public.projects p on p.id = v.project_id
  join public.client_contacts c on c.client_id = p.client_id and c.is_primary
  where p.name = 'Test Cocina'), true, 'the visit points at the main contact, the work address and the responsible');
select is((select (v.starts_at at time zone 'America/Mexico_City')::text from public.project_visits v
  join public.projects p on p.id = v.project_id where p.name = 'Test Cocina'), '2026-12-10 10:00:00',
  'local_starts_at is read in the branch timezone');

-- Agenda ---------------------------------------------------------------------------------------------------------------
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', format($$
  select public.create_prospect('{
    "branch_id":"00000000-0000-0000-0000-0000000000b1","name":"Test Choca",
    "client":{"name":"Test Cliente Choca","kind":"individual"},
    "survey":{"local_starts_at":"2026-12-10T10:30","minutes":60,"responsible_id":"%s"}
  }'::jsonb)$$, pg_temp.u(6))), '^ERR:23P01:', 'an overlapping visit for the same person is rejected');
select is((select count(*) from public.clients where name = 'Test Cliente Choca') + (select count(*) from public.projects where name = 'Test Choca'),
  0::bigint, 'and the whole call rolls back (no client, no project)');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', format($$
  select public.create_prospect('{
    "branch_id":"00000000-0000-0000-0000-0000000000b1","name":"Test Seguida",
    "client":{"id":"00000000-0000-0000-0000-00000000c001"},"address":{"id":"00000000-0000-0000-0000-00000000a001"},
    "survey":{"local_starts_at":"2026-12-10T11:00","minutes":60,"responsible_id":"%s"}
  }'::jsonb)$$, pg_temp.u(6))), '^[0-9a-f-]{36}$', 'a back-to-back visit is allowed and an existing client and address are reused');

-- Validation -----------------------------------------------------------------------------------------------------------
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.create_prospect('{"branch_id":"00000000-0000-0000-0000-0000000000b1","name":"X",
    "client":{"id":"00000000-0000-0000-0000-00000000c001"},"address":{"id":"00000000-0000-0000-0000-00000000a002"}}'::jsonb)$$),
  '^ERR:22023:', 'an address that belongs to another client is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', format($$
  select public.create_prospect('{"branch_id":"00000000-0000-0000-0000-0000000000b1","name":"X",
    "client":{"id":"00000000-0000-0000-0000-00000000c001"},
    "survey":{"local_starts_at":"2026-12-11T09:00","responsible_id":"%s"}}'::jsonb)$$, pg_temp.u(4))),
  '^ERR:22023:', 'a suspended account cannot be the responsible');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.create_prospect('{"branch_id":"00000000-0000-0000-0000-0000000000b1","name":"   ",
    "client":{"id":"00000000-0000-0000-0000-00000000c001"}}'::jsonb)$$),
  '^ERR:23514:', 'a blank project name is rejected');
select is((select status_code from public.projects p where name = 'Test Seguida'), 'visit_scheduled', 'sanity: the earlier prospect stayed');

-- RLS: branch scoping carries over to the children ----------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$select count(*) from public.projects where name like 'Test%'$$), '2',
  'a member of branch 1 sees its projects');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.projects where name like 'Test%'$$), '0',
  'projects:read in another branch sees none');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.project_status_history$$), '0',
  'nor their history');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.project_visits$$), '0',
  'nor their visits');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select count(*) from public.projects where name like 'Test%'$$), '2',
  'an admin sees every branch');

-- Grants ---------------------------------------------------------------------------------------------------------------
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  insert into public.projects (branch_id, client_id, name, status_code)
  values ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-00000000c001', 'Directo', 'new')$$),
  '^ERR:42501:', 'projects cannot be inserted directly, not even by a writer');

-- search_projects ------------------------------------------------------------------------------------------------------
select matches(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.search_projects()$$),
  '^ERR:42501:', 'search_projects needs projects:read');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$select count(*) from public.search_projects('test')$$), '2',
  'a member of branch 1 lists its two projects');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_projects('test')$$), '0',
  'the branch rule is applied inside the DEFINER function: another branch lists none');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$select count(*) from public.search_projects('seguida existente')$$), '1',
  'words match the project name or the client name, in any order');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select count(*) from public.search_projects(null, 'closed')$$), '0', 'the stage filter applies');
update public.projects set status_changed_at = now() - interval '30 days' where name = 'Test Cocina';
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select name from public.search_projects(null, null, true)$$), 'Test Cocina', 'stale_only returns only the project past its threshold');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select count(*) from public.search_projects('test', null, false, null, null, 1, true)$$), '2',
  'limit 1 returns limit + 1 rows (the extra one signals more)');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select name from public.search_projects('test', null, false, (select status_changed_at from public.projects where name = 'Test Seguida'), (select id from public.projects where name = 'Test Seguida'), 5)$$),
  'Test Cocina', 'the cursor continues after the last row shown (newest movement first)');

select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select name from public.search_projects('test', null, false, null, null, 5, false, 'next_visit') limit 1$$),
  'Test Cocina', 'order next_visit lists the soonest upcoming visit first');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select name from public.search_projects('test', null, false, (select v.starts_at from public.project_visits v join public.projects p on p.id = v.project_id where p.name = 'Test Cocina'), (select id from public.projects where name = 'Test Cocina'), 5, false, 'next_visit')$$),
  'Test Seguida', 'next_visit cursor continues with the projects that have no upcoming visit (last)');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select count(*) from public.search_projects(null, null, false, null, null, 5, false, 'bogus')$$),
  '^ERR:22023:', 'an unknown order is rejected');

select * from finish();
rollback;
