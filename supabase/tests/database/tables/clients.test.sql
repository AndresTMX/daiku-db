-- Clients, contacts, addresses and comments: RPCs, RLS, column grants, constraints. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(61);
\ir ../_support/fixtures.inc

-- reader (u2): clients:read.  multi (u6) = reader + writer: read and manage.  basic (u3): nothing.  admin (u1): everything.
insert into public.role_permissions (role, module, action) values
  ('reader', 'clients', 'read'),
  ('writer', 'clients', 'manage');

-- Counted over test names only: the local database may hold real clients too.
insert into public.clients (id, kind, name) values
  ('00000000-0000-0000-0000-00000000c001', 'individual', 'Test Uno'),
  ('00000000-0000-0000-0000-00000000c002', 'company',    'Test Dos');

-- RPC: create_client ----------------------------------------------------------------------------------------------------
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.create_client('individual', '  Test RPC  ')$$),
  '^[0-9a-f-]{36}$', 'clients:manage can create a client');
select is((select responsible_id from public.clients where name = 'Test RPC'), pg_temp.u(1),
  'the responsible defaults to the caller');
select is((select created_by from public.clients where name = 'Test RPC'), pg_temp.u(1),
  'created_by is the caller');
select is((select count(*) from public.clients where name = 'Test RPC'), 1::bigint,
  'the name is stored trimmed');
select matches(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select public.create_client('individual', 'Test X')$$),
  '^ERR:42501:', 'clients:read alone cannot create');
select matches(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select public.create_client('individual', 'Test X')$$),
  '^ERR:42501:', 'a user without grants cannot create');
select matches(pg_temp.run('anon', null, 'aal1', $$select public.create_client('individual', 'Test X')$$),
  '^ERR:42501:', 'anon cannot execute create_client');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.create_client('alien', 'Test X')$$),
  '^ERR:23514:', 'an unknown kind is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.create_client('individual', '   ')$$),
  '^ERR:23514:', 'a blank name is rejected');

-- RLS and column grants on clients --------------------------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.clients where name like 'Test%'$$),
  '3', 'with clients:read a user sees every client, in any branch');
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.clients where name like 'Test%'$$),
  '0', 'without clients:read a user sees none');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  with r as (update public.clients set name = 'Hack' where name = 'Test Uno' returning 1) select count(*) from r$$),
  '0', 'clients:read cannot update');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  with r as (update public.clients set name = 'Test Uno B', active = false where name = 'Test Uno' returning 1) select count(*) from r$$),
  '1', 'clients:manage can rename and archive a client');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  update public.clients set created_by = null where name = 'Test Dos'$$),
  '^ERR:42501:', 'created_by is not updatable');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  insert into public.clients (kind, name) values ('individual', 'Test Direct')$$),
  '^ERR:42501:', 'clients cannot insert directly, not even an admin');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$delete from public.clients where name = 'Test Dos'$$),
  '^ERR:42501:', 'clients are never deleted by a client, not even an admin');

-- Contacts --------------------------------------------------------------------------------------------------------------
select pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Ana', '55 5550 0001', 'ana@test.local', array['decides'], true)$$);
select pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Beto', '55 5550 0002', null, array['pays', 'receives'], true)$$);
select is((select count(*) from public.client_contacts where client_id = '00000000-0000-0000-0000-00000000c002' and is_primary),
  1::bigint, 'a new primary contact replaces the previous one: never two');
select is((select name from public.client_contacts where client_id = '00000000-0000-0000-0000-00000000c002' and is_primary),
  'Beto', 'and the primary is the new one');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Cleo', null, null, array['boss'])$$),
  '^ERR:23514:', 'an unknown contact role is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Cleo', null, 'not-an-email')$$),
  '^ERR:23514:', 'an invalid email is rejected');
select pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.set_primary_client_contact((select id from public.client_contacts where name = 'Ana'))$$);
select is((select name from public.client_contacts where client_id = '00000000-0000-0000-0000-00000000c002' and is_primary),
  'Ana', 'set_primary_client_contact switches the primary contact');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.set_primary_client_contact('00000000-0000-0000-0000-0000000000ff')$$),
  '^ERR:P0002:', 'an unknown contact cannot be made primary');
select matches(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Dani')$$),
  '^ERR:42501:', 'clients:read cannot add a contact');

-- Addresses -------------------------------------------------------------------------------------------------------------
select pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', '  Calle 1 #2  ')$$);
select ok(exists (select 1 from public.client_addresses
    where client_id = '00000000-0000-0000-0000-00000000c002' and label = 'Principal' and street = 'Calle 1 #2'),
  'an address defaults its label and is stored trimmed');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', '  ')$$),
  '^ERR:23514:', 'a blank street is rejected');

-- Contact relationship (a catalog, like the comment categories) ---------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select (count(*) > 0)::text from public.client_contact_relationships$$),
  'true', 'with clients:read a user sees the relationship catalog');
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.client_contact_relationships$$),
  '0', 'without clients:read a user sees none');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  insert into public.client_contact_relationships (code, name) values ('x', 'X')$$),
  '^ERR:42501:', 'the catalog is edited by the server, not by a client, not even an admin');
select pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Eli', null, null, '{}', false, 'spouse')$$);
select is((select relationship from public.client_contacts where name = 'Eli'), 'spouse',
  'a contact stores its relationship to the client');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Fer', null, null, '{}', false, 'nobody')$$),
  '^ERR:22023:', 'an unknown relationship is rejected');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  with r as (update public.client_contacts set relationship = 'family' where name = 'Eli' returning 1) select count(*) from r$$),
  '1', 'clients:manage can change the relationship');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  update public.client_contacts set relationship = 'nobody' where name = 'Eli'$$),
  '^ERR:23503:', 'an unknown relationship is rejected on update too');

-- Address map link (Google Maps only: it is rendered as a link, so the host is whitelisted) -----------------------------
select pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', 'Calle Mapa 1', 'Obra', null, null, null, null, null,
    '  https://maps.app.goo.gl/AbC123  ')$$);
select is((select maps_url from public.client_addresses where street = 'Calle Mapa 1'), 'https://maps.app.goo.gl/AbC123',
  'an address stores its Maps link, trimmed');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', 'Calle X', 'Obra', null, null, null, null, null,
    'https://evil.example/maps/x')$$),
  '^ERR:23514:', 'a link outside Google Maps is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', 'Calle X', 'Obra', null, null, null, null, null,
    'http://www.google.com/maps/place/x')$$),
  '^ERR:23514:', 'a Maps link must be https');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', 'Calle X', 'Obra', null, null, null, null, null,
    'https://google.com.evil.example/maps/x')$$),
  '^ERR:23514:', 'a lookalike domain is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', 'Calle X', 'Obra', null, null, null, null, null,
    'https://www.google.com/maps/place/Foo Bar')$$),
  '^ERR:23514:', 'a link with spaces is rejected');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  with r as (update public.client_addresses set maps_url = 'https://www.google.com/maps/place/Foo' where street = 'Calle Mapa 1' returning 1)
  select count(*) from r$$),
  '1', 'clients:manage can edit the Maps link');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  with r as (update public.client_addresses set street = 'Hack' where street = 'Calle Mapa 1' returning 1) select count(*) from r$$),
  '0', 'clients:read cannot edit an address');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  with r as (update public.client_addresses set street = 'Calle Mapa 2', maps_url = null where street = 'Calle Mapa 1' returning 1)
  select count(*) from r$$),
  '1', 'clients:manage can edit the street and clear the link');

-- Street numbers ---------------------------------------------------------------------------------------------------------
select pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', 'Calle Num', 'Obra', null, null, null, null, null, null, '  12-B ', ' 4 ')$$);
select is((select exterior_number || '|' || interior_number from public.client_addresses where street = 'Calle Num'), '12-B|4',
  'exterior and interior numbers are trimmed and stored');
select is((select exterior_number is null and interior_number is null from public.client_addresses where street = 'Calle Mapa 2'), true,
  'the numbers are optional');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', 'Calle X', 'Obra', null, null, null, null, null, null, repeat('9', 21))$$),
  '^ERR:23514:', 'a number longer than 20 characters is rejected');
select is(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  with r as (update public.client_addresses set exterior_number = 'S/N', interior_number = null where street = 'Calle Num' returning 1) select count(*) from r$$),
  '1', 'clients:manage can edit the numbers');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  with r as (update public.client_addresses set exterior_number = 'Hack' where street = 'Calle Num' returning 1) select count(*) from r$$),
  '0', 'clients:read cannot edit the numbers');

-- Input sanitation ---------------------------------------------------------------------------------------------------------
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.create_client('individual', repeat('a', 121))$$), '^ERR:23514:', 'a client name over 120 characters is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.create_client('individual', E'Ana\nPérez')$$), '^ERR:23514:', 'a client name with control characters is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Ana', 'abc 123')$$), '^ERR:23514:', 'a phone with letters is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Ana', '55 1234 5678', 'Ana@Example.com')$$), '^ERR:23514:', 'an uppercase e-mail is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Ana', '55 1234 5678', 'ana@x')$$), '^ERR:23514:', 'an e-mail without a domain suffix is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.add_client_contact('00000000-0000-0000-0000-00000000c002', 'Ana Sana', '+52 55 1234 5678', 'ana.sana+obra@example.com')$$), '^[0-9a-f-]{36}$', 'a clean contact is accepted');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.add_client_address('00000000-0000-0000-0000-00000000c002', 'Calle X', 'Obra', null, null, null, '123')$$), '^ERR:23514:', 'a postal code that is not 5 digits is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(6), 'aal1', $$
  select public.add_client_comment('00000000-0000-0000-0000-00000000c002', 'general', repeat('x', 2001))$$), '^ERR:23514:', 'a comment over 2000 characters is rejected');

-- Comments (append-only) ------------------------------------------------------------------------------------------------
select pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_comment('00000000-0000-0000-0000-00000000c002', 'general', 'Prefiere llamadas por la tarde')$$);
select is((select created_by from public.client_comments where client_id = '00000000-0000-0000-0000-00000000c002'),
  pg_temp.u(1), 'a comment records its author');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  select public.add_client_comment('00000000-0000-0000-0000-00000000c002', 'nope', 'x')$$),
  '^ERR:22023:', 'an unknown comment category is rejected');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$
  update public.client_comments set body = 'editado'$$),
  '^ERR:42501:', 'comments cannot be edited, not even by an admin');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$delete from public.client_comments$$),
  '^ERR:42501:', 'comments cannot be deleted, not even by an admin');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select count(*) from public.client_comments where client_id = '00000000-0000-0000-0000-00000000c002'$$),
  '1', 'with clients:read a user sees the comments');
select is(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$
  select count(*) from public.client_comments where client_id = '00000000-0000-0000-0000-00000000c002'$$),
  '0', 'without clients:read a user sees no comments');

-- Lifecycle (run as the test owner) -------------------------------------------------------------------------------------
delete from public.clients where id = '00000000-0000-0000-0000-00000000c002';
select ok(not exists (select 1 from public.client_contacts where client_id = '00000000-0000-0000-0000-00000000c002')
  and not exists (select 1 from public.client_addresses where client_id = '00000000-0000-0000-0000-00000000c002')
  and not exists (select 1 from public.client_comments where client_id = '00000000-0000-0000-0000-00000000c002'),
  'removing a client (server side) removes its contacts, addresses and comments');

select pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public.create_client('company', 'Test Resp', '00000000-0000-0000-0000-000000000003')$$);
delete from auth.users where id = pg_temp.u(3);
select ok(exists (select 1 from public.clients where name = 'Test Resp' and responsible_id is null),
  'deleting the responsible account keeps the client and clears the responsible');

select * from finish();
rollback;
