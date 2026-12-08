-- Street and numbers as separate fields. `street` keeps the street name only for new rows; existing rows keep whatever
-- they had (number included): free text is not parsed automatically. Both numbers are optional ("S/N", legacy rows).
alter table public.client_addresses
  add column exterior_number text check (exterior_number is null or (btrim(exterior_number) <> '' and char_length(exterior_number) <= 20)),
  add column interior_number text check (interior_number is null or (btrim(interior_number) <> '' and char_length(interior_number) <= 20));

grant update (exterior_number, interior_number) on public.client_addresses to authenticated;

drop function public.add_client_address(uuid, text, text, text, text, text, text, text, text);

create function public.add_client_address(
  p_client          uuid,
  p_street          text,
  p_label           text default 'Principal',
  p_neighborhood    text default null,
  p_city            text default null,
  p_state           text default null,
  p_postal_code     text default null,
  p_reference       text default null,
  p_maps_url        text default null,
  p_exterior_number text default null,
  p_interior_number text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not public.check_permission('clients', 'manage') then
    raise exception 'permission_denied' using errcode = '42501';
  end if;

  insert into public.client_addresses (client_id, label, street, exterior_number, interior_number, neighborhood, city, state, postal_code, reference, maps_url)
  values (
    p_client, coalesce(nullif(btrim(p_label), ''), 'Principal'), btrim(p_street),
    nullif(btrim(p_exterior_number), ''), nullif(btrim(p_interior_number), ''),
    nullif(btrim(p_neighborhood), ''), nullif(btrim(p_city), ''), nullif(btrim(p_state), ''),
    nullif(btrim(p_postal_code), ''), nullif(btrim(p_reference), ''), nullif(btrim(p_maps_url), '')
  )
  returning id into v_id;
  return v_id;
end;
$$;

revoke execute on function public.add_client_address(uuid, text, text, text, text, text, text, text, text, text, text) from public, anon;
grant execute on function public.add_client_address(uuid, text, text, text, text, text, text, text, text, text, text) to authenticated;
