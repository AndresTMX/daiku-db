-- search_clients: permission, accent/case-insensitive word search, search text upkeep, keyset pagination, total,
-- index use. Run with: supabase test db
begin;
\ir ../_support/helpers.inc
select plan(29);
\ir ../_support/fixtures.inc

insert into public.role_permissions (role, module, action) values ('reader', 'clients', 'read');

-- Every test name carries the tag "zq9" so the counts ignore any real client in the local database.
insert into public.clients (id, kind, name, active) values
  ('00000000-0000-0000-0000-00000000d001', 'individual', 'zq9 José Pérez',      true),
  ('00000000-0000-0000-0000-00000000d002', 'individual', 'zq9 JOSE López',      true),
  ('00000000-0000-0000-0000-00000000d003', 'company',    'zq9 Pepe 100%',       true),
  ('00000000-0000-0000-0000-00000000d004', 'company',    'zq9 under_score',     true),
  ('00000000-0000-0000-0000-00000000d005', 'company',    'zq9 underxscore',     true),
  ('00000000-0000-0000-0000-00000000d006', 'individual', 'zq9 Archivado',       false);
insert into public.clients (kind, name)
  select 'individual', 'zq9 bulk ' || lpad(i::text, 3, '0') from generate_series(1, 120) as i;

-- Contacts of José Pérez: they must make him findable by phone and email.
insert into public.client_contacts (id, client_id, name, phone, email) values
  ('00000000-0000-0000-0000-00000000e001', '00000000-0000-0000-0000-00000000d001', 'Marta Ruiz', '555 123 4567', 'marta.ruiz@zq9.test');

-- Walks every page with the cursor and reports "rows:distinct rows:pages". The extra row is only the "more" signal.
create function pg_temp.walk(p_uid uuid, p_term text, p_limit int) returns text language plpgsql as $$
declare
  v_name text; v_id uuid; v_last_name text; v_last_id uuid;
  v_ids uuid[] := '{}'; v_pages int := 0; n int; r record;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  execute 'set local role authenticated';
  loop
    n := 0;
    for r in select * from public.search_clients(p_term, false, v_name, v_id, p_limit) loop
      n := n + 1;
      exit when n > p_limit;
      v_ids := v_ids || r.id;
      v_last_name := r.name; v_last_id := r.id;
    end loop;
    v_pages := v_pages + 1;
    exit when n <= p_limit;
    v_name := v_last_name; v_id := v_last_id;
  end loop;
  reset role;
  return cardinality(v_ids) || ':' || (select count(distinct x) from unnest(v_ids) as x) || ':' || v_pages;
end $$;

create function pg_temp.plan_of(p_sql text) returns text language plpgsql as $$
declare r record; v text := '';
begin
  for r in execute 'explain ' || p_sql loop v := v || ' ' || r."QUERY PLAN"; end loop;
  return v;
end $$;

-- Permission ------------------------------------------------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 jose')$$),
  '2', 'clients:read can search');
select is(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select count(*) from public.search_clients('zq9 jose')$$),
  '2', 'admin can search');
select matches(pg_temp.run('authenticated', pg_temp.u(3), 'aal1', $$select count(*) from public.search_clients('zq9')$$),
  '^ERR:42501:', 'a user without clients:read cannot search');
select matches(pg_temp.run('anon', null, 'aal1', $$select count(*) from public.search_clients('zq9')$$),
  '^ERR:42501:', 'anon cannot execute search_clients');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$select public._search_key('x')$$),
  '^ERR:42501:', 'the internal helper _search_key is not executable by a client session');
select matches(pg_temp.run('authenticated', pg_temp.u(1), 'aal1', $$update public.clients set search_text = 'x'$$),
  '^ERR:42501:', 'a client session cannot write search_text, not even an admin');

-- Matching ---------------------------------------------------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 josé')$$),
  '2', 'the search ignores accents, also when the term has one');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('ZQ9 JOSE')$$),
  '2', 'the search ignores case');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 pepe 100%')$$),
  '1', 'a typed % is matched literally');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 under_score')$$),
  '1', 'a typed _ is matched literally (it does not match any character)');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 archivado')$$),
  '0', 'archived clients are hidden by default');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 archivado', true)$$),
  '1', 'and returned when asked for');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('perez zq9 jose')$$),
  '1', 'words match in any order');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 jose lopez perez')$$),
  '0', 'every word must match: no client has both López and Pérez');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients($q$zq9' or 'x'='x$q$)$$),
  '0', 'a term with quotes is data, not SQL');

-- The search text follows the contacts and the name --------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 5551234567')$$),
  '1', 'a client is found by the digits of a contact phone typed without spaces');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 marta.ruiz@zq9.test')$$),
  '1', 'a client is found by a contact email');
update public.client_contacts set phone = '999 888 7777' where id = '00000000-0000-0000-0000-00000000e001';
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 5551234567')$$),
  '0', 'editing a contact removes the old phone from the search');
update public.client_contacts set active = false where id = '00000000-0000-0000-0000-00000000e001';
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 marta')$$),
  '0', 'an archived contact is no longer searchable');
update public.clients set name = 'zq9 Renombrado' where id = '00000000-0000-0000-0000-00000000d002';
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 renombrado')$$),
  '1', 'renaming a client updates its search text');

-- Pagination and total ---------------------------------------------------------------------------------------------------
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 bulk', false, null, null, 50)$$),
  '51', 'a page returns limit + 1 rows when there is more');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 bulk', false, null, null, 1000)$$),
  '101', 'the limit is clamped to 100 (+ the "more" row)');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$select count(*) from public.search_clients('zq9 bulk', false, null, null, 0)$$),
  '2', 'a limit of 0 is clamped to 1 (+ the "more" row)');
select is(pg_temp.walk(pg_temp.u(2), 'zq9 bulk', 50), '120:120:3',
  'walking with the cursor visits all 120 clients once, past the 100-row page cap');
select is(pg_temp.walk(pg_temp.u(2), 'zq9 bulk', 40), '120:120:3',
  'an exact multiple of the page size loses and repeats nothing');
select matches(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select count(*) from public.search_clients('zq9', false, 'zq9 bulk 001', null, 50)$$),
  '^ERR:22023:', 'a cursor needs both name and id');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select max(total) from public.search_clients('zq9 bulk', false, null, null, 50, true)$$),
  '120', 'p_with_total returns the number of matches on the first page, not just the page size');
select is(pg_temp.run('authenticated', pg_temp.u(2), 'aal1', $$
  select max(total) from public.search_clients('zq9 bulk', false, null, null, 50)$$),
  null, 'without p_with_total the total is not computed');

-- Index ------------------------------------------------------------------------------------------------------------------
-- On a tiny table the planner may prefer the sort index. Dropping it (rolled back with the test) leaves the trigram index
-- as the only one that can serve the query, which proves the search column matches it, also with several words.
drop index public.clients_name_sort_idx;
set local enable_seqscan = off;
select matches(pg_temp.plan_of($$select 1 from public.clients c where c.search_text like '%abc%' and c.search_text like '%def%'$$),
  'clients_search_trgm_idx', 'a multi-word search can use the trigram index');

select * from finish();
rollback;
