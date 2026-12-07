-- Functions created by postgres are born closed: no EXECUTE for PUBLIC, anon or authenticated.
-- Without this, any new function in public is executable by everyone (Postgres grants EXECUTE to PUBLIC and
-- Supabase's default privileges add anon and authenticated). Each function opts in with an explicit GRANT.
-- service_role keeps its default privilege.
alter default privileges for role postgres revoke execute on functions from public;
alter default privileges for role postgres in schema public revoke execute on functions from anon, authenticated;
