-- Access and permissions model.
-- Design and rules: docs/acceso-permisos.md.
-- Catalog tables use natural keys: roles, modules and actions are always referenced by name, never by id.

-- ---------------------------------------------------------------------------
-- Catalog
-- ---------------------------------------------------------------------------

create table public.roles (
  name        text primary key check (name ~ '^[a-z][a-z0-9_]*$'),
  description text
);

create table public.actions (
  name        text primary key check (name ~ '^[a-z][a-z0-9_]*$'),
  description text
);

create table public.modules (
  name          text primary key check (name ~ '^[a-z][a-z0-9 _]*$'),
  page          text,                           -- only groups the admin screen
  requires_aal2 boolean not null default false, -- MFA required to use this module
  description   text
);

-- ---------------------------------------------------------------------------
-- Grants and user data
-- ---------------------------------------------------------------------------

-- Foreign keys are RESTRICT on purpose: removing a module, action or role must delete its grants explicitly.
create table public.role_permissions (
  role   text not null references public.roles (name)   on delete restrict,
  module text not null references public.modules (name) on delete restrict,
  action text not null references public.actions (name) on delete restrict,
  primary key (role, module, action)
);

create table public.user_permissions (
  user_id uuid not null references auth.users (id) on delete cascade,
  module  text not null references public.modules (name) on delete restrict,
  action  text not null references public.actions (name) on delete restrict,
  primary key (user_id, module, action)
);

-- Roles are global. A user can have several; grants are the union of all of them.
-- No write policies: only server code (service_role) modifies it.
create table public.user_roles (
  user_id uuid not null references auth.users (id) on delete cascade,
  role    text not null references public.roles (name) on delete restrict,
  primary key (user_id, role)
);

create index user_roles_role_idx on public.user_roles (role);

create table public.profiles (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  first_name text not null check (btrim(first_name) <> ''),
  last_name  text not null check (btrim(last_name) <> ''),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create function public._set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

revoke execute on function public._set_updated_at() from public, anon, authenticated;

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function public._set_updated_at();

-- ---------------------------------------------------------------------------
-- Helpers (closed to anon and authenticated; only SECURITY DEFINER code reaches them)
-- ---------------------------------------------------------------------------

-- Single source of suspension state: GoTrue's ban. A ban stops token refresh but the current JWT stays valid
-- until it expires, so this is read live.
create function public._is_account_active(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from auth.users u
    where u.id = p_user_id
      and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= now())
  );
$$;

-- Only place that knows where the roles live.
create function public._roles_of_user(p_user_id uuid)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(ur.role order by ur.role), '{}')
  from public.user_roles ur
  where ur.user_id = p_user_id;
$$;

-- The only grant logic: admin role, individual grant, or grant of any of the user's roles.
create function public._user_has_permission(p_user_id uuid, p_module text, p_action text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    'admin' = any (public._roles_of_user(p_user_id))
    or exists (
      select 1 from public.user_permissions up
      where up.user_id = p_user_id and up.module = p_module and up.action = p_action
    )
    or exists (
      select 1 from public.role_permissions rp
      where rp.role = any (public._roles_of_user(p_user_id)) and rp.module = p_module and rp.action = p_action
    );
$$;

revoke execute on function public._is_account_active(uuid) from public, anon, authenticated;
revoke execute on function public._roles_of_user(uuid) from public, anon, authenticated;
revoke execute on function public._user_has_permission(uuid, text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Gate
-- ---------------------------------------------------------------------------

-- The only thing that decides an access in RLS, RPC or Edge Functions.
-- Unknown module or action raises, so a misspelled name fails in local tests instead of silently denying.
create function public.check_permission(p_module text, p_action text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid           uuid := auth.uid();
  v_requires_aal2 boolean;
begin
  select m.requires_aal2 into v_requires_aal2 from public.modules m where m.name = p_module;
  if not found then
    raise exception 'unknown_module' using errcode = '22023', detail = p_module;
  end if;

  if not exists (select 1 from public.actions a where a.name = p_action) then
    raise exception 'unknown_action' using errcode = '22023', detail = p_action;
  end if;

  if v_uid is null then
    return false;
  end if;
  if not public._is_account_active(v_uid) then
    return false;
  end if;
  if v_requires_aal2 and coalesce(auth.jwt() ->> 'aal', '') <> 'aal2' then
    return false;
  end if;

  return public._user_has_permission(v_uid, p_module, p_action);
end;
$$;

-- Effective permissions of the caller, computed by the same gate. The frontend consumes this and never replicates rules.
create function public.my_permissions()
returns table (module text, action text)
language sql
stable
security definer
set search_path = ''
as $$
  select m.name, a.name
  from public.modules m
  cross join public.actions a
  where public.check_permission(m.name, a.name)
  order by m.name, a.name;
$$;

revoke execute on function public.check_permission(text, text) from public, anon;
revoke execute on function public.my_permissions() from public, anon;
grant execute on function public.check_permission(text, text) to authenticated;
grant execute on function public.my_permissions() to authenticated;

-- ---------------------------------------------------------------------------
-- RPC
-- ---------------------------------------------------------------------------

-- Server-side account setup: used by the admin bootstrap script and by the invite Edge Function (service_role).
-- Profile and roles in one transaction; if it fails the auth user exists without a role, so it has no access.
-- At least one role is required. No permission check inside: EXECUTE is granted to service_role only,
-- and the caller (script or Edge Function) is responsible for validating who asks.
create function public.create_user_profile(p_user_id uuid, p_first_name text, p_last_name text, p_roles text[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(array_length(p_roles, 1), 0) = 0 then
    raise exception 'roles_required' using errcode = '23514';
  end if;

  insert into public.profiles (user_id, first_name, last_name) values (p_user_id, p_first_name, p_last_name);
  insert into public.user_roles (user_id, role) select p_user_id, r from unnest(p_roles) as r group by r;
end;
$$;

revoke execute on function public.create_user_profile(uuid, text, text, text[]) from public, anon, authenticated;
grant execute on function public.create_user_profile(uuid, text, text, text[]) to service_role;

-- Lists every account with its email (which is not copied into profiles).
-- Users without profile or roles also appear, so a failed setup is visible.
create function public.list_users()
returns table (
  user_id         uuid,
  email           text,
  first_name      text,
  last_name       text,
  roles           text[],
  suspended       boolean,
  confirmed       boolean,
  created_at      timestamptz,
  last_sign_in_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  if not public.check_permission('users', 'read') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;

  return query
  select
    u.id,
    u.email::text,
    p.first_name,
    p.last_name,
    coalesce((select array_agg(ur.role order by ur.role) from public.user_roles ur where ur.user_id = u.id), '{}'),
    (u.banned_until is not null and u.banned_until > now()),
    (u.email_confirmed_at is not null),
    u.created_at,
    u.last_sign_in_at
  from auth.users u
  left join public.profiles p on p.user_id = u.id
  where u.deleted_at is null
  order by u.created_at;
end;
$$;

revoke execute on function public.list_users() from public, anon;
grant execute on function public.list_users() to authenticated;

-- ---------------------------------------------------------------------------
-- RLS and privileges
-- ---------------------------------------------------------------------------

alter table public.roles            enable row level security;
alter table public.actions          enable row level security;
alter table public.modules          enable row level security;
alter table public.role_permissions enable row level security;
alter table public.user_permissions enable row level security;
alter table public.user_roles       enable row level security;
alter table public.profiles         enable row level security;

-- Supabase grants everything to anon and authenticated by default: close it, then give back only what is needed.
-- Catalog, grants and roles have no policies: clients read their permissions through my_permissions().
revoke all on table
  public.roles, public.actions, public.modules, public.role_permissions,
  public.user_permissions, public.user_roles, public.profiles
from anon, authenticated;

grant select on public.profiles to authenticated;
grant update (first_name, last_name) on public.profiles to authenticated;

-- Own row, or anyone who can read users. Insert and delete have no grant: server only.
create policy profiles_select on public.profiles
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or (select public.check_permission('users', 'read'))
  );

create policy profiles_update on public.profiles
  for update to authenticated
  using ((select public.check_permission('users', 'manage')))
  with check ((select public.check_permission('users', 'manage')));

-- ---------------------------------------------------------------------------
-- Initial catalog
-- ---------------------------------------------------------------------------

insert into public.roles (name, description) values
  ('admin', 'Full access to every module and action');

insert into public.actions (name, description) values
  ('read',   'View'),
  ('manage', 'Create, edit and delete');

insert into public.modules (name, page, description) values
  ('users', 'administration', 'Accounts, invitations and profiles'),
  ('roles', 'administration', 'Roles and their permissions');
