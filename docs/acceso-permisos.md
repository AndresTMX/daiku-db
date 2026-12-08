# Acceso y permisos (capa de BD)

Diseño y reglas de identidad, permisos y seguridad del esquema de Supabase: RLS, RPC, Edge Functions y catálogo de permisos. Es el diseño objetivo de esta BD. Adaptado del repo `test-heroui-v3-db` (sin su catálogo de módulos), con migraciones tradicionales y nombres en inglés.

> **Alcance de la verificación.** Todo lo marcado como verificado se probó contra el stack local de Supabase (CLI 3.5.0). Nada contra la nube ni producción: el despliegue está descartado hasta nuevo aviso.

## 1. Principios

1. **La seguridad real vive en la base de datos.** El frontend solo cuida la experiencia: oculta lo que no se puede usar.
2. **Una sola implementación de la regla: SQL.** `check_permission(module, action)` decide; el frontend consume `my_permissions()` y no replica reglas.
3. **El JWT identifica, no autoriza.** Ninguna decisión depende de un claim de rol. El rol se lee en vivo: un cambio aplica al instante.
4. **El permiso va sobre el dato sensible, no sobre la página.** Un dato sensible (costos, márgenes) vive en su propia tabla o RPC con su propio módulo; nunca se añade a una respuesta existente.
5. **Deny by default.** RLS en toda tabla de `public`; `anon` sin privilegios; funciones y tablas nacen cerradas.
6. **Todo código con `service_role` valida al llamante.**

## 2. Modelo

| Pieza | Función |
|---|---|
| `modules`, `actions` | Catálogo de capacidades (`users`, `roles`…) y acciones (`read`, `manage`). Se referencian siempre por nombre. `modules.requires_aal2` exige MFA |
| `roles` | Catálogo de roles. **Globales**: un rol vale en todo el sistema. Hoy solo `admin` |
| `role_permissions`, `user_permissions` | Concesiones por rol y por usuario |
| `user_roles` | Roles de cada usuario (uno o varios; las concesiones son la unión). Sin policies de escritura: solo servidor |
| `profiles` | `first_name`, `last_name`; 1:1 con `auth.users`. Se crea desde servidor, sin trigger sobre `auth.users` |

**Decisión de concesión** (`_user_has_permission`, la única lógica): rol `admin` → sí; fila en `user_permissions` → sí; fila en `role_permissions` de alguno de sus roles → sí.

**`check_permission(module, action)`** es el gate: cuenta activa (`_is_account_active`, lee el ban de GoTrue en vivo), **sin cambio de contraseña pendiente** (`_must_change_password`, ver §3), concesión de `auth.uid()` y AAL2 si el módulo lo exige. Devuelve `false` sin rol o con la cuenta suspendida y **lanza error si el módulo o la acción no existen** (`22023`), para que un nombre mal escrito falle en las pruebas.

**Alcance por sucursal:** los roles no se acotan por sucursal; el rol dice *qué* puede hacer un usuario y `user_branches` dice *dónde*. `has_branch_access(branch_id)` es un predicado sobre el llamante: `admin` alcanza todas las sucursales, el resto necesita una fila en `user_branches` y una cuenta suspendida nunca tiene acceso. No decide permisos. Las tablas de datos combinan ambos en RLS: `check_permission('<modulo>', 'read') and has_branch_access(branch_id)`. Sucursal inicial: Punto Sao Paulo (`punto-sao-paulo`), insertada por migración. Los clientes leen `branches` y `user_branches` (con `branches:read` y por pertenencia) y solo actualizan columnas descriptivas; crear o borrar sucursales y membresías es de servidor.

## 3. Cuentas

- **Primer administrador:** `scripts/dev-create-admin.sh` (solo local) crea la cuenta por la API de administración de GoTrue y llama a `create_user_profile` con rol `admin`. No depende de la invitación. Valores en `.env` (ver `.env.example`); sin contraseña definida genera una y la imprime una vez. Se niega a ejecutar contra una URL que no sea local.
- **Alta de cuentas:** no hay invitación por correo. La Edge Function `createUser` (`daiku-functions`) crea la cuenta con una contraseña temporal aleatoria, que se muestra una sola vez, y llama a `create_user_profile`. El registro público está apagado (`enable_signup = false`) y la contraseña mínima es de 12 caracteres con letras y dígitos (`config.jsonc`).
- **Cambio de contraseña forzado, en la BD:** la cuenta con `app_metadata.must_change_password = true` (temporal recién entregada o restablecida) puede autenticarse, pero `check_permission` le niega todo hasta que cambie la contraseña. La bandera se lee en vivo de `auth.users`, no del JWT, así que un token emitido antes del reinicio también queda negado. La Edge Function `changePassword` es la única vía: valida, cambia la contraseña y baja la bandera en una sola llamada.
- **Administración de cuentas solo para `admin` (provisional):** `createUser`, `resetUserPassword` y `setUserActive` exigen `users:manage` y además el rol `admin`, hasta que haya jerarquía de roles. `list_users` (lectura, `users:read`) devuelve sucursales y `must_change_password`; `list_roles` y `list_roles_overview` exponen el catálogo de roles porque `roles` y `role_permissions` no tienen policies.
- **Revocación de sesiones:** `_revoke_user_sessions(user_id, except_session)` borra las filas de `auth.sessions` (y sus refresh tokens en cascada); solo `service_role` puede ejecutarla. Se usa al restablecer o suspender.
- **Suspensión:** ban en GoTrue; `_is_account_active` lo lee. Un ban impide renovar la sesión, pero el JWT vigente sigue válido hasta 1 h: por eso se lee en vivo.
- **Producción:** el primer admin se crea a mano: Authentication > Add user (correo confirmado) y, en el SQL Editor, `select public.create_user_profile('<uuid>', 'Nombre', 'Apellido', array['admin'])`; se propone y se ejecuta solo tras confirmación. Los ajustes de Auth de la nube (contraseña mínima, registro público, URL Configuration) se cambian a mano en el dashboard: `config.jsonc` solo rige en local.

## 4. RLS

- Toda tabla de `public` lleva RLS; `anon` sin privilegios. Tras activar RLS se hace `REVOKE ALL` a `anon` y `authenticated` y se devuelve solo lo necesario.
- Toda policy lleva `to authenticated` y usa `(select auth.uid())` y `(select check_permission(...))` para evaluarse una vez por sentencia.
- Prohibido `USING (true)` en tablas internas y leer `user_metadata`.
- Vistas: `security_invoker`.
- Antes de activar RLS en una tabla en uso: contar las funciones que escriben ahí y no son `SECURITY DEFINER`; heredan el RLS del invocador.
- Realtime: la tabla debe estar en la publicación `supabase_realtime`.
- **Tablas de datos (patrón de `clients`):** `SELECT` y `UPDATE` de columnas concretas por RLS con `check_permission`; los `INSERT` van por RPC `SECURITY DEFINER` (el guardarraíl 3 prohíbe el `INSERT` directo); nada se borra, se archiva con `active = false`; lo que es un historial (comentarios) no tiene `UPDATE` ni `DELETE`. Un dato visible en todas las sucursales usa solo `check_permission`; el que depende de la sucursal suma `has_branch_access(branch_id)`.
- **Listados que pueden crecer:** PostgREST corta toda respuesta en `max_rows` (1000) sin avisar. Se paginan por cursor con una RPC (`search_clients`: orden `(name, id)`; `search_projects`: orden por última actualización de estatus o por próxima visita, con cursor `(clave, id)`; ambas piden `limit + 1` filas, tope de 100); un `OFFSET` o un tope silencioso pierde filas. Una RPC `SECURITY DEFINER` salta el RLS: `search_projects` aplica `has_branch_access` a mano.
- **Proyectos:** `projects` (con estatus de un catálogo `project_statuses`, historial `project_status_history` solo de inserción y visitas `project_visits`) se lee con `check_permission('projects','read') and has_branch_access(branch_id)`; el historial y las visitas heredan esa regla. Las visitas no se traslapan por responsable (restricción de exclusión sobre las `scheduled`). El único alta es `create_prospect`, atómica (cliente, contacto, domicilio, proyecto, historial y visita opcional en una llamada; si algo falla, todo se revierte). Los CHECKs de saneamiento de clientes (longitudes, sin caracteres de control, teléfono, correo y código postal) son la barrera real; el frontend solo normaliza antes.

## 5. Funciones y RPC

- `SECURITY DEFINER` con `SET search_path = ''` y nombres calificados.
- **Pregunta obligatoria al crear una función: ¿quién puede ejecutarla?**
  - Solo otras funciones: prefijo `_`, sin grants a `anon` ni `authenticated` (`_is_account_active`, `_roles_of_user`).
  - Usuarios con un permiso: `check_permission` en la primera línea y `GRANT EXECUTE … TO authenticated`; entra en la lista blanca de los guardarraíles (`my_permissions`, `list_users`, `list_roles`, `list_roles_overview`, `user_directory`, más las de clientes y proyectos).
  - **Directorio de usuarios:** `user_directory()` devuelve solo `user_id`, nombre, apellido y `active` (nunca correos) y se autoriza con `clients:read`, para que quien solo gestiona clientes pueda ver autores y elegir responsables sin tener `users:read`. `list_users` sigue siendo la vía de administración, con correos.
  - Solo servidor: `GRANT EXECUTE … TO service_role` únicamente (`create_user_profile`, `_revoke_user_sessions`).
  - Cualquiera, con o sin sesión: casi nunca; con la razón escrita y un test.
  - Predicado de RLS (`has_branch_access`): ejecutable por `authenticated` porque las policies corren con los privilegios del llamante; solo responde sobre el propio usuario y está exento del guardarraíl 8.
  - Nada de funciones en expresiones de índice: PostgreSQL las evalúa con los privilegios de quien escribe la fila, y obligarían a dar `EXECUTE` a `authenticated`. La búsqueda de clientes indexa la columna `search_text`, mantenida por triggers `SECURITY DEFINER`, y `_search_key` queda cerrada.
- **Las funciones nacen cerradas.** La migración `close_default_privileges` quita `EXECUTE` a `PUBLIC`, `anon` y `authenticated` por defecto. Aun así, cada función termina con su `REVOKE`/`GRANT` explícito como segunda barrera.
- Errores como claves `snake_case` con `ERRCODE` `42501` (permiso) o `23514` (validación).

## 6. Edge Functions

Solo para lo que requiere `service_role`. `requirePermission(req, module, action)` en `_shared/` verifica el JWT, rechaza la llave pública y llama a `check_permission` con la sesión del llamante; `service_role` se usa después. Las funciones de administración de cuentas (`createUser`, `resetUserPassword`, `setUserActive`) exigen además el rol `admin`; `changePassword` solo pide un JWT válido (no usa `check_permission`, porque la cuenta con cambio pendiente no tiene permisos). Detalle en el repo `daiku-functions`.

## 7. Cómo crece el catálogo

- **Alta:** una migración que inserta módulo y acciones y siembra concesiones por nombre de rol; después se regeneran los tipos del frontend.
- **Baja:** primero se elimina el código que lo usa; la migración borra las concesiones y luego el módulo. Las FK son `RESTRICT`, no `CASCADE`.
- **Renombrar:** una alta más una baja. Un módulo es una entidad o dato sensible real, no un bundle de conveniencia.

## 8. Flujo de cambios

Esquema **tradicional**: cada cambio es una migración en `supabase/migrations/`, escrita a mano con `supabase migration new <nombre>`. Una migración ya mergeada no se edita: se crea otra. Al cambiar una función se usa `create or replace function` repitiendo el cuerpo completo y sus grants.

1. Escribir la prueba y verla fallar.
2. Escribir la migración.
3. `supabase db reset`, `supabase db lint` y `supabase test db`.
4. Commit con migración, prueba y documentación del cambio.

A producción solo con el SQL exacto propuesto y confirmado.

## 9. Checklist para código nuevo

- [ ] La tabla nueva tiene RLS y policies con `check_permission`; `anon` sin privilegios; `to authenticated` en cada policy.
- [ ] El dato sensible nuevo vive en su propia tabla o RPC, con su permiso.
- [ ] Respondida «¿quién puede ejecutar esta función?» y reflejada en el nombre, los grants y los tests.
- [ ] La función es `SECURITY DEFINER` con `search_path = ''` y valida el permiso en la primera línea.
- [ ] Termina con `REVOKE ALL … FROM PUBLIC, anon, authenticated` y su `GRANT` explícito; si es RPC para clientes, está en la lista blanca de `00_guardrails.test.sql`.
- [ ] Agregados, listados, orden, búsqueda y exportaciones respetan el permiso del dato de origen.
- [ ] Hay pruebas con casos de denegación (`docs/testing.md`).
- [ ] `supabase db reset`, `db lint` y `test db` en verde.

## 10. Verificado en local y pendiente

**Verificado (2026-12-07, stack local):** reset desde cero con las 14 migraciones y 232 pruebas pgTAP (10 guardarraíles, matriz de `check_permission` incluido el cambio de contraseña forzado, RLS por tabla y contrato de cada RPC: clientes y su búsqueda por cursor de 120 filas, `create_prospect`, `search_projects`, `list_users`, `list_roles*`); e2e de navegador con `daiku-app`; creación del admin con el script, login con JWT real, `anon` con 401 en `my_permissions` y 403 al leer `role_permissions` directo con el JWT del admin.

**Sin verificar:** cualquier cosa contra la nube: las migraciones y las Edge Functions sobre el proyecto real, el workflow `deploy.yml` (nunca ha corrido), SMTP de producción, el plan de Supabase y las claves de firma; ban real de GoTrue con la app; costo de la lectura en vivo con datos reales; Realtime con RLS por permiso.

**Diferido por el supervisor de seguridad:** auditoría de acciones de cuentas (I5) y AAL2/MFA para el módulo `users` (I6).
