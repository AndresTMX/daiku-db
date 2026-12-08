-- Project listing: search by words (project or client name), stage filter, "no movement" filter and keyset pagination.
-- Same contract as search_clients: returns up to p_limit + 1 rows (p_limit clamped to 1..100); the extra row only signals
-- "there is more". p_order picks the order: 'changed' (default) = newest status change first, cursor key = status_changed_at;
-- 'next_visit' = soonest upcoming visit first, projects without one last, cursor key = coalesce(next_visit_at, 'infinity').
-- The cursor is (key, id) of the last row shown. p_with_total adds
-- the number of matches to every row (ask for it on the first page only).
-- SECURITY DEFINER skips RLS, so the branch rule is applied here by hand: every row must pass has_branch_access.
-- "Stale" = the stage is prospect/active, the status has a threshold and the last status change is older than it.
create function public.search_projects(
  p_search           text default null,
  p_stage            text default null,
  p_stale_only       boolean default false,
  p_after_key        timestamptz default null,
  p_after_id         uuid default null,
  p_limit            integer default 50,
  p_with_total       boolean default false,
  p_order            text default 'changed'
)
returns table (
  id                uuid,
  name              text,
  client_id         uuid,
  client_name       text,
  branch_id         uuid,
  branch_name       text,
  status_code       text,
  status_name       text,
  stage             text,
  status_changed_at timestamptz,
  stale             boolean,
  responsible_id    uuid,
  next_visit_at     timestamptz,
  address_summary   text,
  total             bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_term  text := nullif(btrim(p_search), '');
  v_words text[] := '{}';
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
begin
  if not public.check_permission('projects', 'read') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;
  if (p_after_key is null) <> (p_after_id is null) then
    raise exception 'invalid_cursor' using errcode = '22023';
  end if;
  if p_order not in ('changed', 'next_visit') then
    raise exception 'invalid_order' using errcode = '22023';
  end if;
  if p_stage is not null and p_stage not in ('prospect', 'active', 'closed', 'lost') then
    raise exception 'invalid_stage' using errcode = '22023';
  end if;
  if v_term is not null then
    select coalesce(array_agg(w), '{}') into v_words
    from (select w from unnest(regexp_split_to_array(public._search_key(v_term), '\s+')) as w where w <> '' limit 8) s;
  end if;

  return query
  with base as (
    select
      p.id, p.name, p.client_id, c.name as client_name, p.branch_id, b.name as branch_name,
      p.status_code, s.name as status_name, s.stage, p.status_changed_at,
      (s.stage in ('prospect', 'active') and s.stale_after_days is not null
        and p.status_changed_at < now() - make_interval(days => s.stale_after_days)) as stale,
      p.responsible_id,
      (select min(v.starts_at) from public.project_visits v
        where v.project_id = p.id and v.status = 'scheduled' and v.starts_at >= now()) as next_visit_at,
      (select concat_ws(', ', nullif(btrim(concat_ws(' ', a.street, a.exterior_number)), ''), a.neighborhood)
        from public.client_addresses a where a.id = p.address_id) as address_summary,
      public._search_key(concat_ws(' ', p.name, c.search_text)) as key
    from public.projects p
    join public.clients c on c.id = p.client_id
    join public.branches b on b.id = p.branch_id
    join public.project_statuses s on s.code = p.status_code
    where p.active and public.has_branch_access(p.branch_id)
  ),
  matched as (
    select * from base m
    where (p_stage is null or m.stage = p_stage)
      and (not p_stale_only or m.stale)
      and not exists (select 1 from unnest(v_words) w where position(w in m.key) = 0)
  )
  select
    m.id, m.name, m.client_id, m.client_name, m.branch_id, m.branch_name, m.status_code, m.status_name, m.stage,
    m.status_changed_at, m.stale, m.responsible_id, m.next_visit_at, m.address_summary,
    case when p_with_total then (select count(*) from matched) else null end
  from matched m
  where p_after_key is null
    or case when p_order = 'next_visit'
         then (coalesce(m.next_visit_at, 'infinity'::timestamptz), m.id) > (p_after_key, p_after_id)
         else (m.status_changed_at, m.id) < (p_after_key, p_after_id) end
  order by
    case when p_order = 'next_visit' then coalesce(m.next_visit_at, 'infinity'::timestamptz) end asc,
    case when p_order <> 'next_visit' then m.status_changed_at end desc,
    case when p_order = 'next_visit' then m.id end asc,
    m.id desc
  limit v_limit + 1;
end;
$$;

revoke execute on function public.search_projects(text, text, boolean, timestamptz, uuid, integer, boolean, text) from public, anon;
grant execute on function public.search_projects(text, text, boolean, timestamptz, uuid, integer, boolean, text) to authenticated;
