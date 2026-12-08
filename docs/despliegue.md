# Despliegue a producción

La base de producción solo cambia cuando algo entra a `main`: el PR necesita 1 aprobación y el check `database` en verde (ruleset). Ahí corre `.github/workflows/deploy.yml`; nadie aplica migraciones a mano.

## Cómo funciona
1. `push` a `main` (o ejecución manual del workflow) dispara `deploy`.
2. Se omite si no existe la variable de repositorio `SUPABASE_PROJECT_REF`: sin ella el merge no toca ninguna base.
3. `supabase db push --dry-run` muestra las migraciones pendientes y luego `supabase db push` las aplica. **Nunca** `--include-seed`: `seed.sql` es solo local y no va a producción.

## Configuración (una vez)
En GitHub, repo `daiku-db` (Settings > Secrets and variables > Actions):

| Tipo | Nombre | Valor |
|---|---|---|
| Variable de repositorio | `SUPABASE_PROJECT_REF` | ref del proyecto de producción |
| Secreto, environment `production` | `SUPABASE_ACCESS_TOKEN` | token personal de Supabase (si es solo para CI, mejor uno dedicado) |
| Secreto, environment `production` | `SUPABASE_DB_PASSWORD` | contraseña de la base (rol `postgres`) |

Opcional: en Settings > Environments > `production`, exigir un revisor para que cada despliegue espere aprobación.

## Orden entre repos
`daiku-db` primero (las funciones usan sus RPC), luego `daiku-functions` y por último `daiku-app` (Vercel despliega desde `main`). Mientras el PR de la BD no esté mergeado, el CI de la app puede apuntar a su rama con la variable `DB_REF`.

## Ajustes de Auth (a mano, en el dashboard de Supabase)
El despliegue aplica migraciones, no la configuración de Auth. Hay que fijarla una vez:
- Authentication > Sign In / Providers: **Allow new users to sign up** apagado. Manual linking, anonymous sign-ins y Confirm email también apagados (no hay SMTP).
- Mismo lugar, proveedor Email (déjalo activo): **Minimum password length** = `12` caracteres y **Password Requirements** = Letters and digits.
- Authentication > URL Configuration: Site URL = URL del frontend; Redirect URLs = esa URL con `/**`.

## Primer administrador
Nadie puede entrar hasta que exista un admin: el registro público está apagado y dar de alta usuarios exige un admin. Se crea una sola vez, **después** del primer despliegue:

1. Dashboard > Authentication > Users > Add user > Create new user: correo, contraseña de 12 o más caracteres con letras y números, y **Auto Confirm User**. Anota el `uuid` que aparece.
2. SQL Editor:
   ```sql
   select public.create_user_profile('<uuid>', '<nombre>', '<apellido>', array['admin']);
   ```

Si se ejecuta antes del despliegue falla con `42883: function public.create_user_profile(...) does not exist`: las migraciones aún no están en producción. No se rompe nada; el usuario del paso 1 se conserva y basta repetir el paso 2 cuando el workflow `deploy` termine en verde.

`scripts/dev-create-admin.sh` es solo para el stack local y se niega a correr contra otra URL.

## Qué no cubre
- Los datos semilla (nunca se suben).
- Deshacer migraciones: son hacia adelante; un error se corrige con una migración nueva.
- Lo no verificado contra el proyecto real: el primer `db push`, el plan de Supabase y el SMTP de producción.
