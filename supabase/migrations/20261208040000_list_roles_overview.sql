-- Roles screen (read-only): each role with its description, how many users hold it and its grants.
-- `roles` and `role_permissions` have no policies on purpose, so this DEFINER function exposes them, authorized with roles:read.
-- `admin` is a system exception in _user_has_permission (no rows in role_permissions): it is reported with full_access = true
-- and every module/action of the catalog, so the screen shows what it really can do.
create function public.list_roles_overview()
returns table (name text, description text, user_count bigint, full_access boolean, permissions jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  if not public.check_permission('roles', 'read') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;

  return query
  select
    r.name,
    r.description,
    (select count(*) from public.user_roles ur where ur.role = r.name),
    r.name = 'admin',
    case when r.name = 'admin'
      then coalesce((select jsonb_agg(jsonb_build_object('module', m.name, 'action', a.name) order by m.name, a.name)
                     from public.modules m cross join public.actions a), '[]'::jsonb)
      else coalesce((select jsonb_agg(jsonb_build_object('module', rp.module, 'action', rp.action) order by rp.module, rp.action)
                     from public.role_permissions rp where rp.role = r.name), '[]'::jsonb)
    end
  from public.roles r
  order by (r.name = 'admin') desc, r.name;
end;
$$;

revoke execute on function public.list_roles_overview() from public, anon;
grant execute on function public.list_roles_overview() to authenticated;
