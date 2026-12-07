-- Clients: the account, its contacts, its addresses and an append-only comment log.
-- Visibility: a client is visible to everyone with clients:read, in every branch (decision of the business), so the
-- policies use check_permission only, no has_branch_access. Branch scoping returns with projects and visits.
-- The stage (prospect / client) is NOT stored: it is derived from projects once that module exists.
-- Writes: INSERTs go through RPCs (the guardrails forbid direct INSERT for clients); edits use column grants + RLS.
-- Nothing is deleted: rows are archived with `active = false`.

create table public.clients (
  id             uuid primary key default gen_random_uuid(),
  kind           text not null check (kind in ('individual', 'company', 'developer')),
  name           text not null check (btrim(name) <> ''),
  responsible_id uuid references auth.users (id) on delete set null,
  active         boolean not null default true,
  created_by     uuid references auth.users (id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

create index clients_responsible_idx on public.clients (responsible_id);
create index clients_name_idx on public.clients (lower(name));

create trigger clients_set_updated_at
  before update on public.clients
  for each row execute function public._set_updated_at();

-- One row per person we talk to. Roles say what they do in the job: decides, pays, receives on site.
create table public.client_contacts (
  id         uuid primary key default gen_random_uuid(),
  client_id  uuid not null references public.clients (id) on delete cascade,
  name       text not null check (btrim(name) <> ''),
  phone      text check (phone is null or btrim(phone) <> ''),
  email      text check (email is null or email ~ '^[^@\s]+@[^@\s]+$'),
  roles      text[] not null default '{}' check (roles <@ array['decides', 'pays', 'receives']),
  is_primary boolean not null default false,
  active     boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index client_contacts_client_idx on public.client_contacts (client_id);
-- At most one primary contact per client among the active ones.
create unique index client_contacts_one_primary on public.client_contacts (client_id) where is_primary and active;

create trigger client_contacts_set_updated_at
  before update on public.client_contacts
  for each row execute function public._set_updated_at();

-- A client has N addresses; a visit picks one of them.
create table public.client_addresses (
  id           uuid primary key default gen_random_uuid(),
  client_id    uuid not null references public.clients (id) on delete cascade,
  label        text not null default 'Principal' check (btrim(label) <> ''),
  street       text not null check (btrim(street) <> ''),
  neighborhood text,
  city         text,
  state        text,
  postal_code  text,
  reference    text,
  active       boolean not null default true,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create index client_addresses_client_idx on public.client_addresses (client_id);

create trigger client_addresses_set_updated_at
  before update on public.client_addresses
  for each row execute function public._set_updated_at();

-- Categories are data, not an enum, so the business can add one without a migration.
create table public.client_comment_categories (
  code       text primary key check (code ~ '^[a-z][a-z0-9_]*$'),
  name       text not null check (btrim(name) <> ''),
  sort_order smallint not null default 0,
  active     boolean not null default true
);

-- Append-only: no UPDATE or DELETE grant. A correction is a new comment.
create table public.client_comments (
  id         uuid primary key default gen_random_uuid(),
  client_id  uuid not null references public.clients (id) on delete cascade,
  category   text not null references public.client_comment_categories (code),
  body       text not null check (btrim(body) <> ''),
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

create index client_comments_client_idx on public.client_comments (client_id, created_at desc);

-- RPCs ------------------------------------------------------------------------------------------------------------------
-- SECURITY DEFINER because the caller has no INSERT grant; each one authorizes first with check_permission.

create function public.create_client(p_kind text, p_name text, p_responsible uuid default null)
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

  insert into public.clients (kind, name, responsible_id, created_by)
  values (p_kind, btrim(p_name), coalesce(p_responsible, auth.uid()), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

-- A new primary contact replaces the previous one in the same statement, so there is never a moment without or with two.
create function public.add_client_contact(
  p_client  uuid,
  p_name    text,
  p_phone   text default null,
  p_email   text default null,
  p_roles   text[] default '{}',
  p_primary boolean default false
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

  if p_primary then
    update public.client_contacts set is_primary = false where client_id = p_client and is_primary;
  end if;
  insert into public.client_contacts (client_id, name, phone, email, roles, is_primary)
  values (p_client, btrim(p_name), nullif(btrim(p_phone), ''), nullif(btrim(p_email), ''), coalesce(p_roles, '{}'), p_primary)
  returning id into v_id;
  return v_id;
end;
$$;

create function public.set_primary_client_contact(p_contact uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_client uuid;
begin
  if not public.check_permission('clients', 'manage') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;

  select client_id into v_client from public.client_contacts where id = p_contact and active;
  if not found then
    raise exception 'contact_not_found' using errcode = 'P0002';
  end if;

  update public.client_contacts set is_primary = false where client_id = v_client and is_primary and id <> p_contact;
  update public.client_contacts set is_primary = true where id = p_contact;
end;
$$;

create function public.add_client_address(
  p_client       uuid,
  p_street       text,
  p_label        text default 'Principal',
  p_neighborhood text default null,
  p_city         text default null,
  p_state        text default null,
  p_postal_code  text default null,
  p_reference    text default null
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

  insert into public.client_addresses (client_id, label, street, neighborhood, city, state, postal_code, reference)
  values (
    p_client, coalesce(nullif(btrim(p_label), ''), 'Principal'), btrim(p_street),
    nullif(btrim(p_neighborhood), ''), nullif(btrim(p_city), ''), nullif(btrim(p_state), ''),
    nullif(btrim(p_postal_code), ''), nullif(btrim(p_reference), '')
  )
  returning id into v_id;
  return v_id;
end;
$$;

create function public.add_client_comment(p_client uuid, p_category text, p_body text)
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
  if not exists (select 1 from public.client_comment_categories where code = p_category and active) then
    raise exception 'unknown_category' using errcode = '22023', detail = p_category;
  end if;

  insert into public.client_comments (client_id, category, body, created_by)
  values (p_client, p_category, btrim(p_body), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

revoke execute on function public.create_client(text, text, uuid) from public, anon;
revoke execute on function public.add_client_contact(uuid, text, text, text, text[], boolean) from public, anon;
revoke execute on function public.set_primary_client_contact(uuid) from public, anon;
revoke execute on function public.add_client_address(uuid, text, text, text, text, text, text, text) from public, anon;
revoke execute on function public.add_client_comment(uuid, text, text) from public, anon;
grant execute on function public.create_client(text, text, uuid) to authenticated;
grant execute on function public.add_client_contact(uuid, text, text, text, text[], boolean) to authenticated;
grant execute on function public.set_primary_client_contact(uuid) to authenticated;
grant execute on function public.add_client_address(uuid, text, text, text, text, text, text, text) to authenticated;
grant execute on function public.add_client_comment(uuid, text, text) to authenticated;

-- RLS and privileges ----------------------------------------------------------------------------------------------------

alter table public.clients                  enable row level security;
alter table public.client_contacts          enable row level security;
alter table public.client_addresses         enable row level security;
alter table public.client_comment_categories enable row level security;
alter table public.client_comments          enable row level security;

revoke all on table public.clients, public.client_contacts, public.client_addresses,
  public.client_comment_categories, public.client_comments from anon, authenticated;

grant select on public.clients, public.client_contacts, public.client_addresses,
  public.client_comment_categories, public.client_comments to authenticated;
-- Editable columns only. Creation is by RPC; is_primary only changes through set_primary_client_contact / add_client_contact.
grant update (kind, name, responsible_id, active) on public.clients to authenticated;
grant update (name, phone, email, roles, active) on public.client_contacts to authenticated;
grant update (label, street, neighborhood, city, state, postal_code, reference, active) on public.client_addresses to authenticated;

create policy clients_select on public.clients
  for select to authenticated using ((select public.check_permission('clients', 'read')));
create policy clients_update on public.clients
  for update to authenticated
  using ((select public.check_permission('clients', 'manage')))
  with check ((select public.check_permission('clients', 'manage')));

create policy client_contacts_select on public.client_contacts
  for select to authenticated using ((select public.check_permission('clients', 'read')));
create policy client_contacts_update on public.client_contacts
  for update to authenticated
  using ((select public.check_permission('clients', 'manage')))
  with check ((select public.check_permission('clients', 'manage')));

create policy client_addresses_select on public.client_addresses
  for select to authenticated using ((select public.check_permission('clients', 'read')));
create policy client_addresses_update on public.client_addresses
  for update to authenticated
  using ((select public.check_permission('clients', 'manage')))
  with check ((select public.check_permission('clients', 'manage')));

create policy client_comment_categories_select on public.client_comment_categories
  for select to authenticated using ((select public.check_permission('clients', 'read')));
create policy client_comments_select on public.client_comments
  for select to authenticated using ((select public.check_permission('clients', 'read')));

-- Initial data ------------------------------------------------------------------------------------------------------------

insert into public.modules (name, page, description) values
  ('clients', 'sales', 'Clients, their contacts, addresses and comments');

-- Placeholder categories: the business can rename, add or archive them (they are rows, not code).
insert into public.client_comment_categories (code, name, sort_order) values
  ('general',     'General',      10),
  ('preferences', 'Preferencias', 20),
  ('logistics',   'Logística',    30);
