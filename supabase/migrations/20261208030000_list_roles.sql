-- Role catalog for the admin screens (who can be assigned what). `roles` has no policies on purpose (clients read their own
-- permissions through my_permissions()), so the catalog is exposed through this function, authorized with users:read.
create function public.list_roles()
returns table (name text, description text)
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

  return query select r.name, r.description from public.roles r order by r.name;
end;
$$;

revoke execute on function public.list_roles() from public, anon;
grant execute on function public.list_roles() to authenticated;
