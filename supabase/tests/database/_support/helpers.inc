-- Shared helpers. Included with \ir from each test file, inside that file's transaction.
-- Everything here is temporary (pg_temp) and vanishes with the rollback; nothing is installed in the database.
create extension if not exists pgtap with schema extensions;

-- Deterministic user ids: pg_temp.u(1) .. pg_temp.u(6).
create function pg_temp.u(n int) returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid;
$$;

-- Runs a scalar query as a database role with the given JWT claims (the same inputs PostgREST gives
-- auth.uid() / auth.jwt()). Returns the value as text, or 'ERR:<sqlstate>:<message>' if it raised.
create function pg_temp.run(p_role text, p_uid uuid, p_aal text, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', p_role, 'aal', p_aal)::text, true);
  execute format('set local role %I', p_role);
  begin
    execute p_sql into v;
  exception when others then
    v := 'ERR:' || sqlstate || ':' || sqlerrm;
  end;
  reset role;
  return v;
end $$;
