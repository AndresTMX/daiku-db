-- Client details used by the contacts, addresses and comments tabs:
--   1. contact relationship to the client (a catalog, like the comment categories),
--   2. a Google Maps link on each address,
--   3. user_directory(): names (never emails) so the UI can show who wrote a comment or who is assigned something.

-- 1. Contact relationship -----------------------------------------------------------------------------------------------
-- `roles` says what a contact does in the job (decides, pays, receives); this says who they are to the client.
-- A catalog, not an enum, so the business can add one without a migration.
create table public.client_contact_relationships (
  code       text primary key check (code ~ '^[a-z][a-z0-9_]*$'),
  name       text not null check (btrim(name) <> ''),
  sort_order smallint not null default 0,
  active     boolean not null default true
);

alter table public.client_contact_relationships enable row level security;
revoke all on table public.client_contact_relationships from anon, authenticated;
grant select on public.client_contact_relationships to authenticated;
create policy client_contact_relationships_select on public.client_contact_relationships
  for select to authenticated using ((select public.check_permission('clients', 'read')));

-- Placeholder values: they are rows, so the business can rename, add or archive them.
insert into public.client_contact_relationships (code, name, sort_order) values
  ('owner',      'Titular',                10),
  ('spouse',     'Cónyuge o pareja',       20),
  ('family',     'Familiar',               30),
  ('designer',   'Arquitecto o diseñador', 40),
  ('manager',    'Administrador',          50),
  ('employee',   'Empleado',               60),
  ('contractor', 'Contratista',            70);

alter table public.client_contacts
  add column relationship text references public.client_contact_relationships (code);
grant update (relationship) on public.client_contacts to authenticated;

-- The signature changes (one more parameter), so the function is replaced: grants are given again below.
drop function public.add_client_contact(uuid, text, text, text, text[], boolean);

create function public.add_client_contact(
  p_client       uuid,
  p_name         text,
  p_phone        text default null,
  p_email        text default null,
  p_roles        text[] default '{}',
  p_primary      boolean default false,
  p_relationship text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not public.check_permission('clients', 'manage') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;
  if p_relationship is not null and not exists (
    select 1 from public.client_contact_relationships where code = p_relationship and active
  ) then
    raise exception 'unknown_relationship' using errcode = '22023', detail = p_relationship;
  end if;

  if p_primary then
    update public.client_contacts set is_primary = false where client_id = p_client and is_primary;
  end if;
  insert into public.client_contacts (client_id, name, phone, email, roles, is_primary, relationship)
  values (p_client, btrim(p_name), nullif(btrim(p_phone), ''), nullif(btrim(p_email), ''), coalesce(p_roles, '{}'), p_primary, p_relationship)
  returning id into v_id;
  return v_id;
end;
$$;

revoke execute on function public.add_client_contact(uuid, text, text, text, text[], boolean, text) from public, anon;
grant execute on function public.add_client_contact(uuid, text, text, text, text[], boolean, text) to authenticated;

-- 2. Address map link ---------------------------------------------------------------------------------------------------
-- The link is rendered as an <a>, so only https links to Google Maps are accepted (no other host, no spaces, bounded length).
alter table public.client_addresses
  add column maps_url text check (
    maps_url is null or (
      length(maps_url) <= 2048
      and maps_url !~ '\s'
      and maps_url ~* '^https://((www\.)?google\.[a-z]{2,3}(\.[a-z]{2})?/maps|maps\.google\.[a-z]{2,3}(\.[a-z]{2})?|maps\.app\.goo\.gl|goo\.gl/maps)([/?#].*)?$'
    )
  );
grant update (maps_url) on public.client_addresses to authenticated;

drop function public.add_client_address(uuid, text, text, text, text, text, text, text);

create function public.add_client_address(
  p_client       uuid,
  p_street       text,
  p_label        text default 'Principal',
  p_neighborhood text default null,
  p_city         text default null,
  p_state        text default null,
  p_postal_code  text default null,
  p_reference    text default null,
  p_maps_url     text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not public.check_permission('clients', 'manage') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;

  insert into public.client_addresses (client_id, label, street, neighborhood, city, state, postal_code, reference, maps_url)
  values (
    p_client, coalesce(nullif(btrim(p_label), ''), 'Principal'), btrim(p_street),
    nullif(btrim(p_neighborhood), ''), nullif(btrim(p_city), ''), nullif(btrim(p_state), ''),
    nullif(btrim(p_postal_code), ''), nullif(btrim(p_reference), ''), nullif(btrim(p_maps_url), '')
  )
  returning id into v_id;
  return v_id;
end;
$$;

revoke execute on function public.add_client_address(uuid, text, text, text, text, text, text, text, text) from public, anon;
grant execute on function public.add_client_address(uuid, text, text, text, text, text, text, text, text) to authenticated;

-- 3. Name directory -----------------------------------------------------------------------------------------------------
-- `profiles` is readable only by its owner or with users:read, and list_users returns emails. The UI needs names alone:
-- who wrote a comment, who is assigned to a visit. Authorized with clients:read for now (that is where names are shown);
-- when other modules need it, this function is replaced with the union of their permissions.
-- Suspended accounts stay listed (their old comments keep their author); `active` says whether they can take work.
create function public.user_directory()
returns table (
  user_id    uuid,
  first_name text,
  last_name  text,
  active     boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  if not public.check_permission('clients', 'read') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;

  return query
  select
    p.user_id,
    p.first_name,
    p.last_name,
    (u.email_confirmed_at is not null and (u.banned_until is null or u.banned_until <= now()))
  from public.profiles p
  join auth.users u on u.id = p.user_id
  where u.deleted_at is null
  order by p.first_name, p.last_name;
end;
$$;

revoke execute on function public.user_directory() from public, anon;
grant execute on function public.user_directory() to authenticated;
