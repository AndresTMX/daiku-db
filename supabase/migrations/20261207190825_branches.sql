-- Branches (locations) and per-branch access.
-- Roles stay global (see docs/acceso-permisos.md): a role says WHAT a user can do, user_branches says WHERE.
-- Data tables from the next modules combine both in RLS:
--   check_permission('<module>', 'read') and has_branch_access(branch_id)

create table public.branches (
  id         uuid primary key default gen_random_uuid(),
  code       text not null unique check (code ~ '^[a-z][a-z0-9_-]*$'),
  name       text not null check (btrim(name) <> ''),
  address    text,
  timezone   text not null default 'America/Mexico_City',
  active     boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger branches_set_updated_at
  before update on public.branches
  for each row execute function public._set_updated_at();

-- RESTRICT on purpose: a branch with members cannot disappear silently. Deleting the user removes the membership.
create table public.user_branches (
  user_id    uuid not null references auth.users (id) on delete cascade,
  branch_id  uuid not null references public.branches (id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (user_id, branch_id)
);

create index user_branches_branch_idx on public.user_branches (branch_id);

-- Predicate used by RLS policies: does the CALLER have access to this branch?
-- Admins reach every branch; everyone else needs a row in user_branches. Suspended accounts never do.
-- It does not check permissions (that is check_permission's job) and only answers about the caller,
-- so exposing it leaks nothing. Executable by authenticated because policies run with the caller's privileges.
create function public.has_branch_access(p_branch_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if p_branch_id is null or v_uid is null then
    return false;
  end if;
  if not public._is_account_active(v_uid) then
    return false;
  end if;

  return 'admin' = any (public._roles_of_user(v_uid))
    or exists (
      select 1 from public.user_branches ub
      where ub.user_id = v_uid and ub.branch_id = p_branch_id
    );
end;
$$;

revoke execute on function public.has_branch_access(uuid) from public, anon;
grant execute on function public.has_branch_access(uuid) to authenticated;

-- RLS and privileges ----------------------------------------------------------------------------------------------------

alter table public.branches      enable row level security;
alter table public.user_branches enable row level security;

revoke all on table public.branches, public.user_branches from anon, authenticated;

-- Clients read; they update only descriptive columns of a branch (never code). Creating or deleting branches and
-- memberships is server-side (service_role or a future RPC).
grant select on public.branches to authenticated;
grant update (name, address, timezone, active) on public.branches to authenticated;
grant select on public.user_branches to authenticated;

create policy branches_select on public.branches
  for select to authenticated
  using ((select public.check_permission('branches', 'read')) and public.has_branch_access(id));

create policy branches_update on public.branches
  for update to authenticated
  using ((select public.check_permission('branches', 'manage')) and public.has_branch_access(id))
  with check ((select public.check_permission('branches', 'manage')) and public.has_branch_access(id));

-- Own memberships, or anyone who can read users.
create policy user_branches_select on public.user_branches
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or (select public.check_permission('users', 'read'))
  );

-- Initial data ------------------------------------------------------------------------------------------------------------

insert into public.modules (name, page, description) values
  ('branches', 'administration', 'Branches and their members');

insert into public.branches (code, name) values
  ('punto-sao-paulo', 'Punto Sao Paulo');
