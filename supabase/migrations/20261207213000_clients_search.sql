-- Client search, keyset pagination and change notifications.
--
-- Why an RPC and not PostgREST filters: the search must ignore accents and case, match several words in any order,
-- use a trigram index (an ILIKE with a leading wildcard cannot use a btree) and page with a cursor, because
-- PostgREST caps any response at max_rows (1000) and would silently cut a longer list. It stays in the database,
-- under check_permission, so there is no second authorization layer to keep in sync (an Edge Function with the
-- service key would bypass RLS).
--
-- The text to search is precomputed in clients.search_text (name + the active contacts' names, phones and emails,
-- normalized) and maintained by triggers, so ONE trigram index serves the search. Concatenating columns of several
-- tables inside the query would defeat any index. The index is on a plain column on purpose: an index on an
-- expression is evaluated with the privileges of whoever writes the row, which would force EXECUTE on the helper
-- for every client session.

create extension if not exists pg_trgm with schema extensions;
create extension if not exists unaccent with schema extensions;

-- unaccent() is only STABLE; with the dictionary fixed it is safe to declare IMMUTABLE.
-- Internal: used by the triggers and by search_clients, never by a client session.
create function public._search_key(p_text text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select extensions.unaccent('extensions.unaccent'::regdictionary, lower(p_text));
$$;

-- Text a client is found by: its name and its ACTIVE contacts (name, phone, phone digits only, email).
create function public._client_search_text(p_name text, p_client uuid)
returns text
language sql
stable
set search_path = ''
as $$
  select public._search_key(concat_ws(' ', p_name, (
    select string_agg(concat_ws(' ', ct.name, ct.phone, regexp_replace(coalesce(ct.phone, ''), '\D', '', 'g'), ct.email), ' ')
    from public.client_contacts ct
    where ct.client_id = p_client and ct.active
  )));
$$;

alter table public.clients add column search_text text not null default '';

-- The client's own name.
create function public._clients_refresh_search_text()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.search_text := public._client_search_text(new.name, new.id);
  return new;
end;
$$;

create trigger clients_refresh_search_text
  before insert or update of name on public.clients
  for each row execute function public._clients_refresh_search_text();

-- Its contacts. SECURITY DEFINER: a client session can edit contacts but cannot write clients.search_text.
-- It touches updated_at too (any change to a client's contacts is a change to the client).
create function public._client_contacts_refresh_search_text()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_client uuid;
begin
  if tg_op = 'DELETE' then
    v_client := old.client_id;
  else
    v_client := new.client_id;
  end if;
  update public.clients c set search_text = public._client_search_text(c.name, c.id) where c.id = v_client;
  return null;
end;
$$;

create trigger client_contacts_refresh_search_text
  after insert or update or delete on public.client_contacts
  for each row execute function public._client_contacts_refresh_search_text();

-- Rows that already existed.
update public.clients set search_text = public._client_search_text(name, id);

revoke execute on function public._search_key(text) from public, anon, authenticated;
revoke execute on function public._client_search_text(text, uuid) from public, anon, authenticated;
revoke execute on function public._clients_refresh_search_text() from public, anon, authenticated;
revoke execute on function public._client_contacts_refresh_search_text() from public, anon, authenticated;

create index clients_search_trgm_idx on public.clients using gin (search_text extensions.gin_trgm_ops);
-- Sort and cursor order. Replaces the lower(name) index, which no query uses.
create index clients_name_sort_idx on public.clients (name, id);
drop index public.clients_name_idx;

-- Returns up to p_limit + 1 rows (p_limit is clamped to 1..100). The extra row is only the signal "there is more":
-- the caller shows p_limit rows and, if it got p_limit + 1, asks for the next page with the cursor (last name, last id).
-- A cursor needs both parts. The search term is split into words (at most 8); EVERY word must appear in the
-- client's search text, in any order. An empty search returns everything.
-- p_with_total adds the number of matching rows to every returned row (the caller asks for it on the first page
-- only: counting walks all the matches). It is meaningful without a cursor.
-- The WHERE clause is built dynamically because the number of words varies and a fixed list of optional patterns
-- would force a generic plan that cannot use the trigram index. Every word enters as a quoted literal (%L).
create function public.search_clients(
  p_search           text default null,
  p_include_inactive boolean default false,
  p_after_name       text default null,
  p_after_id         uuid default null,
  p_limit            integer default 50,
  p_with_total       boolean default false
)
returns table (id uuid, kind text, name text, active boolean, created_at timestamptz, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_term  text := nullif(btrim(p_search), '');
  v_word  text;
  v_where text := '';
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
begin
  if not public.check_permission('clients', 'read') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;
  if (p_after_name is null) <> (p_after_id is null) then
    raise exception 'invalid_cursor' using errcode = '22023';
  end if;

  -- Each word is matched literally: LIKE wildcards typed by the user are escaped.
  if v_term is not null then
    for v_word in
      select w from unnest(regexp_split_to_array(public._search_key(v_term), '\s+')) as w where w <> '' limit 8
    loop
      v_where := v_where || format(
        ' and c.search_text like %L',
        '%' || replace(replace(replace(v_word, '\', '\\'), '%', '\%'), '_', '\_') || '%'
      );
    end loop;
  end if;

  return query execute format(
    'select c.id, c.kind, c.name, c.active, c.created_at, %s
       from public.clients c
      where ($1 or c.active)%s
        and ($2::text is null or (c.name, c.id) > ($2::text, $3::uuid))
      order by c.name, c.id
      limit $4',
    case when p_with_total then 'count(*) over ()' else 'null::bigint' end,
    v_where
  ) using p_include_inactive, p_after_name, p_after_id, v_limit + 1;
end;
$$;

revoke execute on function public.search_clients(text, boolean, text, uuid, integer, boolean) from public, anon;
grant execute on function public.search_clients(text, boolean, text, uuid, integer, boolean) to authenticated;

-- Change notifications ----------------------------------------------------------------------------------------------
-- The app listens to clients through Realtime only to invalidate its cached lists (it never copies the data). Realtime
-- applies the SELECT policy, so a session only hears about rows it may read. Contacts changes reach the app because
-- they touch clients.search_text.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.clients;
  end if;
end;
$$;
