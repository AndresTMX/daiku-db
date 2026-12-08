-- Guardrails: rules over the WHOLE schema, so a future migration cannot forget them. Run with: supabase test db
-- Supabase's default privileges make a new function in public executable by PUBLIC, anon and authenticated.
-- A function (or table) without explicit REVOKE/GRANT is therefore open to everyone; these tests catch that.
-- The allowlists below are deliberate: to expose a new RPC or table, add it here in the same commit (review point).
begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

-- 1. RLS everywhere -----------------------------------------------------------------------------------------------------
select is_empty($$
  select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity$$,
  'every table in public has RLS enabled');

-- 2-4. Table privileges ------------------------------------------------------------------------------------------------
select is_empty($$
  select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm')
    and (has_table_privilege('anon', c.oid, 'select,insert,update,delete,truncate,references,trigger')
      or has_any_column_privilege('anon', c.oid, 'select,insert,update,references'))$$,
  'anon has no privilege on any table or view in public');

select is_empty($$
  select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm')
    and has_table_privilege('authenticated', c.oid, 'insert,delete,truncate,references,trigger')$$,
  'authenticated cannot insert, delete or truncate any table in public (writes go through RPC or service_role)');

select is_empty($$
  select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm')
    and has_any_column_privilege('authenticated', c.oid, 'select,insert,update,references')
    and not (c.relname = any (array['profiles', 'branches', 'user_branches',
      'clients', 'client_contacts', 'client_contact_relationships', 'client_addresses', 'client_comment_categories', 'client_comments',
      'project_statuses', 'projects', 'project_status_history', 'project_visits']))$$,
  'authenticated only reaches the allowlisted tables (profiles, branches, user_branches and the clients tables)');

-- 5-6. Function privileges ---------------------------------------------------------------------------------------------
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prokind in ('f', 'p')
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
    and has_function_privilege('anon', p.oid, 'execute')$$,
  'no function in public is executable by anon (a missing REVOKE leaves it open through PUBLIC)');

select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prokind in ('f', 'p')
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
    and has_function_privilege('authenticated', p.oid, 'execute')
    and not (p.proname = any (array['check_permission', 'my_permissions', 'list_users', 'has_branch_access',
      'create_client', 'add_client_contact', 'set_primary_client_contact', 'add_client_address', 'add_client_comment', 'search_clients', 'create_prospect', 'search_projects', 'list_roles', 'list_roles_overview',
      'user_directory']))$$,
  'authenticated can only execute the allowlisted RPCs');

-- 7. SECURITY DEFINER hygiene ------------------------------------------------------------------------------------------
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) cfg where cfg like 'search_path=%')$$,
  'every SECURITY DEFINER function pins its search_path');

-- 8. Every exposed RPC authorizes (heuristic: its body must call check_permission) -------------------------------------
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prokind in ('f', 'p')
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
    and has_function_privilege('authenticated', p.oid, 'execute')
    and not (p.proname = any (array['check_permission', 'has_branch_access']))
    and p.prosrc !~ 'check_permission'$$,
  'every RPC executable by authenticated calls check_permission, except the predicates (heuristic: matches its source text)');

-- 9. Views must respect the caller's RLS -------------------------------------------------------------------------------
select is_empty($$
  select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'v'
    and not coalesce(c.reloptions @> array['security_invoker=true'], false)$$,
  'every view in public is security_invoker (otherwise it bypasses RLS)');

-- 10. Functions are born closed ------------------------------------------------------------------------------------------
-- The default privileges are set by the close_default_privileges migration. Probe: a function created with no grants.
-- Kept last, so the probe does not show up in the scans above. It vanishes with the rollback.
create function public.zz_guardrail_probe() returns int language sql as $$ select 1 $$;
select ok(
  not has_function_privilege('anon', 'public.zz_guardrail_probe()', 'execute')
  and not has_function_privilege('authenticated', 'public.zz_guardrail_probe()', 'execute'),
  'a function created without grants is closed to PUBLIC, anon and authenticated (default privileges)');

select * from finish();
rollback;
