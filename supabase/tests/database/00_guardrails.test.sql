-- Guardarraíl: toda tabla de `public` debe tener RLS activado.
begin;
select plan(1);

select is(
  (select count(*)::int
     from pg_class c
     join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relkind in ('r', 'p')
      and not c.relrowsecurity),
  0,
  'todas las tablas de public tienen RLS activado'
);

select * from finish();
rollback;
