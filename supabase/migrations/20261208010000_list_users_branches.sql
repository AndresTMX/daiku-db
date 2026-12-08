-- list_users also returns each account's branches and whether it still has to change its temporary password.
-- Accounts are created from the app with a temporary password (Edge Function createUser, no e-mail): the flag lives in
-- auth.users.raw_app_meta_data (only the service role can write it), so the admin screen can show who has not logged in
-- and changed it yet. The return type changes, so the function is dropped and recreated with the same grants.
drop function public.list_users();

create function public.list_users()
returns table (
  user_id              uuid,
  email                text,
  first_name           text,
  last_name            text,
  roles                text[],
  suspended            boolean,
  confirmed            boolean,
  created_at           timestamptz,
  last_sign_in_at      timestamptz,
  branches             jsonb,
  must_change_password boolean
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
    u.last_sign_in_at,
    coalesce(
      (select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
         from public.user_branches ub join public.branches b on b.id = ub.branch_id where ub.user_id = u.id),
      '[]'::jsonb),
    coalesce((u.raw_app_meta_data ->> 'must_change_password') = 'true', false)
  from auth.users u
  left join public.profiles p on p.user_id = u.id
  where u.deleted_at is null
  order by u.created_at;
end;
$$;

revoke execute on function public.list_users() from public, anon;
grant execute on function public.list_users() to authenticated;
