-- Forced password change is enforced in the database, not only in the SPA.
-- An account with app_metadata.must_change_password = true (temporary password just delivered) gets no permission from the
-- gate: whoever holds the temporary password can authenticate, but RLS, RPCs and Edge Functions all answer "denied" until
-- the password is changed. The flag is read live from auth.users (not from the JWT), so a token issued before the reset
-- is also denied. check_permission is the single gate, so this one change covers every caller.

create function public._must_change_password(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select u.raw_app_meta_data ->> 'must_change_password' = 'true'
    from auth.users u
    where u.id = p_user_id
  ), false);
$$;

revoke execute on function public._must_change_password(uuid) from public, anon, authenticated;

create or replace function public.check_permission(p_module text, p_action text)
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
  if public._must_change_password(v_uid) then
    return false;
  end if;
  if v_requires_aal2 and coalesce(auth.jwt() ->> 'aal', '') <> 'aal2' then
    return false;
  end if;

  return public._user_has_permission(v_uid, p_module, p_action);
end;
$$;

-- Sessions of an account, for server code only (service_role). After a password reset or a suspension the existing sessions
-- (and their refresh tokens, which cascade) must stop working; GoTrue's admin API can only sign out the caller's own session.
-- p_except_session keeps one session alive (the one that just changed its own password).
create function public._revoke_user_sessions(p_user_id uuid, p_except_session uuid default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from auth.sessions s
  where s.user_id = p_user_id
    and (p_except_session is null or s.id <> p_except_session);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function public._revoke_user_sessions(uuid, uuid) from public, anon, authenticated;
grant execute on function public._revoke_user_sessions(uuid, uuid) to service_role;
