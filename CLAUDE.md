# daiku-db

Migraciones y pruebas de la base de datos Supabase de Daiku. Repo hermano de `daiku-functions` (Edge Functions) y `daiku-app` (frontend).

## Stack
- Supabase CLI 3.5.0, Postgres 17, esquema **tradicional**: SQL versionado en `supabase/migrations/` (sin `schemas/` declarativo).
- Pruebas con pgTAP en `supabase/tests/database/`.

## Rutas
- `/home/andres/daiku-db`
- `supabase/migrations/`: una migración por cambio, generada con `supabase migration new <nombre>`.
- `supabase/tests/database/*.test.sql`: pgTAP.
- `supabase/seed.sql`: solo datos de desarrollo.
- `scripts/dev-create-admin.sh`: crea el primer administrador local (valores en `.env`, plantilla `.env.example`).
- `docs/acceso-permisos.md` (modelo y reglas de seguridad) y `docs/testing.md` (política de pruebas): leerlos antes de tocar permisos, RLS o funciones.

## Comandos
- `supabase start -x imgproxy,vector,logflare`: stack local (Docker).
- `supabase db reset`: reaplica migraciones y seed desde cero.
- `supabase db lint`: lint del esquema.
- `supabase test db`: pruebas pgTAP.

## Flujo
1. Rama desde `main`, `supabase migration new`, escribir SQL, escribir prueba pgTAP.
2. `db reset` + `db lint` + `test db` en local.
3. PR a `main`. Merge solo con CI verde (check `database`) y 1 aprobación de otra persona.
4. Nunca editar una migración ya mergeada: crear otra.

## Reglas
- Toda tabla en `public` lleva RLS (lo verifica `00_guardrails.test.sql`).
- Nada contra producción sin autorización explícita; las escrituras se proponen con el SQL exacto.
- Sin push directo a `main` (ruleset en GitHub).

## Gotchas
- Los puertos locales por defecto (54321-54327) chocan con otros proyectos Supabase locales: para uno antes de levantar el otro.
- La versión del CLI en `.github/workflows/ci.yml` debe coincidir con la local.
- `supabase db reset` borra también las cuentas locales: volver a correr `scripts/dev-create-admin.sh` después. Para probar una migración nueva sin perderlas: `supabase migration up`.
- PostgREST corta cualquier respuesta en `max_rows = 1000` (`config.jsonc`) sin avisar: los listados que crecen se paginan con una RPC por cursor (ver `search_clients`).
- No indexes expresiones con funciones propias: PostgreSQL las evalúa con los privilegios de quien escribe y los `UPDATE` fallarían sin `EXECUTE` para `authenticated`. Indexa una columna normal (`clients.search_text`) mantenida por triggers `SECURITY DEFINER`.
- Las tablas de datos siguen el patrón de `docs/acceso-permisos.md` §4: `INSERT` por RPC, `UPDATE` por columnas, archivar en vez de borrar.
