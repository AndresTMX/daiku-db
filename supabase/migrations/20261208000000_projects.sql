-- Projects (slice 1): a prospect is a project whose status stage is 'prospect' (no accepted quote yet).
-- The status is the single source of truth; `stage` lives in the catalog so the business can add statuses without code.
-- Visibility: check_permission('projects', 'read') AND has_branch_access(branch_id). Child tables inherit it through the
-- projects policy (their policies read `projects`, which applies the caller's RLS).
-- Writes: only through create_prospect for now (SECURITY DEFINER; it authorizes first). Nothing is deleted.
-- Out of scope here: quotes, payments, invoices, files (separate modules / later slices).

create extension if not exists btree_gist with schema extensions;

insert into public.modules (name, page, description) values
  ('projects', 'sales', 'Projects: prospects, status history and survey visits');

-- 1. Parents need composite keys so a project can never point at another client's address or contact ---------------------
alter table public.client_addresses add constraint client_addresses_client_id_id_key unique (client_id, id);
alter table public.client_contacts  add constraint client_contacts_client_id_id_key  unique (client_id, id);

-- 2. Status catalog --------------------------------------------------------------------------------------------------------
-- Rows, not an enum. `stale_after_days` feeds the "no movement" widget (null = never stale). Placeholder values.
create table public.project_statuses (
  code             text primary key check (code ~ '^[a-z][a-z0-9_]*$'),
  name             text not null check (btrim(name) <> ''),
  stage            text not null check (stage in ('prospect', 'active', 'closed', 'lost')),
  sort_order       integer not null default 0,
  stale_after_days integer check (stale_after_days is null or stale_after_days > 0),
  active           boolean not null default true
);

insert into public.project_statuses (code, name, stage, sort_order, stale_after_days) values
  ('new',             'Nuevo',            'prospect', 10, 7),
  ('visit_scheduled', 'Visita agendada',  'prospect', 20, 7),
  ('visited',         'Visitado',         'prospect', 30, 7),
  ('quoted',          'Cotizado',         'prospect', 40, 14),
  ('accepted',        'Aceptado',         'active',   50, 14),
  ('in_progress',     'En proceso',       'active',   60, 14),
  ('completed',       'Terminado',        'closed',   70, null),
  ('lost',            'Perdido',          'lost',     80, null),
  ('cancelled',       'Cancelado',        'lost',     90, null);

-- 3. Projects --------------------------------------------------------------------------------------------------------------
create table public.projects (
  id                uuid primary key default gen_random_uuid(),
  branch_id         uuid not null references public.branches (id) on delete restrict,
  client_id         uuid not null references public.clients (id) on delete restrict,
  name              text not null check (btrim(name) <> '' and char_length(name) <= 120 and name !~ '[[:cntrl:]]'),
  description       text check (description is null or char_length(description) <= 2000),
  address_id        uuid,
  status_code       text not null references public.project_statuses (code),
  -- Only a status change moves it: comments, files or edits never reset the "no movement" clock.
  status_changed_at timestamptz not null default now(),
  responsible_id    uuid references auth.users (id) on delete set null,
  active            boolean not null default true,
  created_by        uuid references auth.users (id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  unique (id, client_id),
  foreign key (client_id, address_id) references public.client_addresses (client_id, id)
);

create index projects_client_idx on public.projects (client_id);
create index projects_branch_status_idx on public.projects (branch_id, status_code);
create index projects_status_changed_idx on public.projects (status_changed_at desc, id);

create trigger projects_set_updated_at
  before update on public.projects
  for each row execute function public._set_updated_at();

-- 4. Status history (append-only; written by create_prospect and the future status-change function) -----------------------
create table public.project_status_history (
  id         uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects (id) on delete cascade,
  from_code  text references public.project_statuses (code),
  to_code    text not null references public.project_statuses (code),
  reason     text check (reason is null or char_length(reason) <= 500),
  changed_by uuid references auth.users (id) on delete set null,
  changed_at timestamptz not null default now()
);

create index project_status_history_project_idx on public.project_status_history (project_id, changed_at desc);

-- 5. Survey visits ---------------------------------------------------------------------------------------------------------
-- One responsible per visit. The exclusion constraint is the agenda rule: the same person cannot have two scheduled visits
-- that overlap (atomic, no race). Cancelled and done visits free the slot.
create table public.project_visits (
  id             uuid primary key default gen_random_uuid(),
  project_id     uuid not null,
  client_id      uuid not null,
  starts_at      timestamptz not null,
  ends_at        timestamptz not null,
  responsible_id uuid references auth.users (id) on delete set null,
  address_id     uuid,
  contact_id     uuid,
  status         text not null default 'scheduled' check (status in ('scheduled', 'done', 'cancelled')),
  notes          text check (notes is null or char_length(notes) <= 1000),
  created_by     uuid references auth.users (id) on delete set null,
  created_at     timestamptz not null default now(),
  check (ends_at > starts_at),
  foreign key (project_id, client_id) references public.projects (id, client_id) on delete cascade,
  foreign key (client_id, address_id) references public.client_addresses (client_id, id),
  foreign key (client_id, contact_id) references public.client_contacts (client_id, id),
  constraint project_visits_no_overlap exclude using gist (
    responsible_id with =, tstzrange(starts_at, ends_at) with &&
  ) where (status = 'scheduled')
);

create index project_visits_project_idx on public.project_visits (project_id, starts_at);

-- 6. RLS and privileges ----------------------------------------------------------------------------------------------------
alter table public.project_statuses       enable row level security;
alter table public.projects               enable row level security;
alter table public.project_status_history enable row level security;
alter table public.project_visits         enable row level security;

revoke all on table public.project_statuses, public.projects, public.project_status_history, public.project_visits
  from anon, authenticated;
grant select on public.project_statuses, public.projects, public.project_status_history, public.project_visits to authenticated;

create policy project_statuses_select on public.project_statuses
  for select to authenticated using ((select public.check_permission('projects', 'read')));

create policy projects_select on public.projects
  for select to authenticated
  using ((select public.check_permission('projects', 'read')) and (select public.has_branch_access(branch_id)));

-- The subquery reads `projects` with the caller's RLS, so branch scoping carries over to the children.
create policy project_status_history_select on public.project_status_history
  for select to authenticated
  using (exists (select 1 from public.projects p where p.id = project_id));

create policy project_visits_select on public.project_visits
  for select to authenticated
  using (exists (select 1 from public.projects p where p.id = project_id));

-- 7. The name directory also serves project screens (who is responsible for a visit) ---------------------------------------
create or replace function public.user_directory()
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
  if not (public.check_permission('clients', 'read') or public.check_permission('projects', 'read')) then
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

-- 8. create_prospect -------------------------------------------------------------------------------------------------------
-- One atomic call from the "new prospect" form: client (existing or new, with its main contact), the work address, the
-- project, its first history row and, optionally, the survey visit. Any failure rolls everything back.
-- Reuses create_client / add_client_contact / add_client_address, so their rules and constraints stay in one place.
--
-- p_payload shape (all keys optional unless stated):
--   branch_id (required), name (required), description,
--   client:       {"id": uuid}  |  {"name": text, "kind": text}                       (required)
--   main_contact: {"name","phone","email","relationship"}   only with a new client
--   address:      {"id": uuid}  |  {"label","street","exterior_number","interior_number","neighborhood","city",
--                                   "state","postal_code","reference","maps_url"}
--   survey:       {"local_starts_at": "YYYY-MM-DDTHH:MI", "minutes": 15..480, "responsible_id": uuid,
--                  "contact": {"id": uuid} | {"main": true} | {"name","phone","email","relationship"}}
-- local_starts_at is wall-clock time in the branch's timezone.
-- Errors: 42501 permission_denied; 22023 invalid_payload / client_not_found / address_not_found / contact_not_found /
-- responsible_inactive; 23P01 agenda_conflict (the responsible already has a visit at that time).
create function public.create_prospect(p_payload jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch      uuid;
  v_tz          text;
  v_client_in   jsonb := p_payload -> 'client';
  v_main_in     jsonb := p_payload -> 'main_contact';
  v_addr_in     jsonb := p_payload -> 'address';
  v_survey      jsonb := p_payload -> 'survey';
  v_contact_in  jsonb;
  v_client      uuid;
  v_main        uuid;
  v_address     uuid;
  v_contact     uuid;
  v_responsible uuid;
  v_starts      timestamptz;
  v_minutes     integer;
  v_status      text;
  v_project     uuid;
begin
  if not public.check_permission('projects', 'manage') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;
  if jsonb_typeof(p_payload) is distinct from 'object' or v_client_in is null then
    raise exception 'invalid_payload' using errcode = '22023';
  end if;

  v_branch := nullif(p_payload ->> 'branch_id', '')::uuid;
  if not public.has_branch_access(v_branch) then
    raise exception 'permission_denied' using errcode = '42501', detail = 'branch';
  end if;
  select timezone into v_tz from public.branches where id = v_branch and active;
  if v_tz is null then
    raise exception 'invalid_payload' using errcode = '22023', detail = 'branch';
  end if;

  -- Client ------------------------------------------------------------------------------------------------------------
  if v_client_in ? 'id' then
    v_client := (v_client_in ->> 'id')::uuid;
    if not exists (select 1 from public.clients where id = v_client and active) then
      raise exception 'client_not_found' using errcode = '22023';
    end if;
  else
    -- Creating a client, contact or address is also a clients:manage action (create_client re-checks it).
    v_client := public.create_client(v_client_in ->> 'kind', v_client_in ->> 'name');
    if v_main_in is not null and nullif(btrim(v_main_in ->> 'name'), '') is not null then
      v_main := public.add_client_contact(
        v_client, v_main_in ->> 'name', v_main_in ->> 'phone', v_main_in ->> 'email', '{}', true, v_main_in ->> 'relationship');
    end if;
  end if;

  -- Work address ------------------------------------------------------------------------------------------------------
  if v_addr_in is not null then
    if v_addr_in ? 'id' then
      select id into v_address from public.client_addresses
        where id = (v_addr_in ->> 'id')::uuid and client_id = v_client and active;
      if v_address is null then
        raise exception 'address_not_found' using errcode = '22023';
      end if;
    else
      v_address := public.add_client_address(
        v_client, v_addr_in ->> 'street', coalesce(v_addr_in ->> 'label', 'Principal'),
        v_addr_in ->> 'neighborhood', v_addr_in ->> 'city', v_addr_in ->> 'state', v_addr_in ->> 'postal_code',
        v_addr_in ->> 'reference', v_addr_in ->> 'maps_url', v_addr_in ->> 'exterior_number', v_addr_in ->> 'interior_number');
    end if;
  end if;

  -- Survey ------------------------------------------------------------------------------------------------------------
  if v_survey is not null then
    v_responsible := nullif(v_survey ->> 'responsible_id', '')::uuid;
    if v_responsible is null or not public._is_account_active(v_responsible) then
      raise exception 'responsible_inactive' using errcode = '22023';
    end if;
    v_starts := ((v_survey ->> 'local_starts_at')::timestamp) at time zone v_tz;
    v_minutes := coalesce((v_survey ->> 'minutes')::integer, 60);
    if v_starts is null or v_minutes < 15 or v_minutes > 480 then
      raise exception 'invalid_payload' using errcode = '22023', detail = 'survey';
    end if;

    v_contact_in := v_survey -> 'contact';
    if v_contact_in is not null then
      if v_contact_in ? 'id' then
        select id into v_contact from public.client_contacts
          where id = (v_contact_in ->> 'id')::uuid and client_id = v_client and active;
        if v_contact is null then
          raise exception 'contact_not_found' using errcode = '22023';
        end if;
      elsif coalesce((v_contact_in ->> 'main')::boolean, false) then
        v_contact := v_main;
      elsif nullif(btrim(v_contact_in ->> 'name'), '') is not null then
        v_contact := public.add_client_contact(
          v_client, v_contact_in ->> 'name', v_contact_in ->> 'phone', v_contact_in ->> 'email', '{}', false,
          v_contact_in ->> 'relationship');
      end if;
    end if;
  end if;

  -- Project, history and visit ----------------------------------------------------------------------------------------
  v_status := case when v_survey is null then 'new' else 'visit_scheduled' end;

  insert into public.projects (branch_id, client_id, name, description, address_id, status_code, responsible_id, created_by)
  values (
    v_branch, v_client, btrim(coalesce(p_payload ->> 'name', '')), nullif(btrim(p_payload ->> 'description'), ''),
    v_address, v_status, coalesce(v_responsible, auth.uid()), auth.uid())
  returning id into v_project;

  insert into public.project_status_history (project_id, from_code, to_code, reason, changed_by)
  values (v_project, null, v_status, 'created', auth.uid());

  if v_survey is not null then
    begin
      insert into public.project_visits (project_id, client_id, starts_at, ends_at, responsible_id, address_id, contact_id, created_by)
      values (v_project, v_client, v_starts, v_starts + make_interval(mins => v_minutes), v_responsible, v_address, v_contact, auth.uid());
    exception when exclusion_violation then
      raise exception 'agenda_conflict' using errcode = '23P01';
    end;
  end if;

  return v_project;
end;
$$;

revoke execute on function public.create_prospect(jsonb) from public, anon;
grant execute on function public.create_prospect(jsonb) to authenticated;
