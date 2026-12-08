# daiku-db

Migraciones y pruebas de la base de datos Supabase de Daiku. Repo hermano de `daiku-functions` (Edge Functions) y `daiku-app` (frontend).

## Stack
- Supabase CLI 3.5.0, Postgres 17, esquema **tradicional**: SQL versionado en `supabase/migrations/` (sin `schemas/` declarativo).
- Pruebas con pgTAP en `supabase/tests/database/`.

## Rutas
- `/home/andres/daiku-db`
- `supabase/migrations/`: una migración por cambio, generada con `supabase migration new <nombre>`.
- `supabase/tests/database/*.test.sql`: pgTAP.
- `supabase/seed.sql`: solo datos de desarrollo y ficticios (6 clientes, 3 sucursales de ejemplo y 7 proyectos). **Nunca va a producción**: el deploy no usa seed.
- `scripts/dev-create-admin.sh`: crea el primer administrador **solo en local** (se niega a correr contra una URL no local; valores en `.env`, plantilla `.env.example`).
- `.github/workflows/`: `ci.yml` (check `database`) y `deploy.yml` (migraciones a producción, ver "Flujo").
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

## Despliegue a producción
- `deploy.yml` corre al hacer push a `main` (o a mano con `workflow_dispatch`): `supabase db push --dry-run` y luego `supabase db push`, **sin seed**. Usa el environment `production`.
- Se omite mientras no exista la variable de repositorio `SUPABASE_PROJECT_REF`: mergear no toca ninguna BD hasta que se configure producción a propósito.
- Necesita `SUPABASE_PROJECT_REF` (variable) y los secretos `SUPABASE_ACCESS_TOKEN` y `SUPABASE_DB_PASSWORD` (environment `production`). Opcional: exigir revisor en ese environment.
- **Orden de merge: este repo primero**, luego `daiku-functions` y `daiku-app`.
- **A mano en el dashboard de Supabase** (no viaja en migraciones): Authentication > Sign In / Providers > Email (registro público apagado, contraseña mínima 12 con letras y dígitos, igual que `supabase/config.jsonc`) y Authentication > URL Configuration (Site URL y redirecciones del frontend).
- **Primer admin en producción**, a mano: Authentication > Add user (correo confirmado) y luego, en el SQL Editor: `select public.create_user_profile('<uuid>', 'Nombre', 'Apellido', array['admin'])`. No usar `dev-create-admin.sh`.
- Guía completa del despliegue (secretos, variables, orden, ajustes manuales, primer admin): [docs/despliegue.md](docs/despliegue.md).
- Sin verificar contra la nube: estas migraciones, SMTP y el plan de Supabase.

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
- `check_permission` devuelve `false` a una cuenta con `must_change_password` (lee la bandera en vivo de `auth.users`): una temporal sin cambiar no abre RLS, RPC ni Edge Functions.
- Las pruebas pgTAP son 232 (suma de los `plan()`); al agregar archivos o casos se ajusta cada `plan(n)`.
- Las tablas de datos siguen el patrón de `docs/acceso-permisos.md` §4: `INSERT` por RPC, `UPDATE` por columnas, archivar en vez de borrar.
