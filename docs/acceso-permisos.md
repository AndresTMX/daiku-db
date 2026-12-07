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

**`check_permission(module, action)`** es el gate: cuenta activa (`_is_account_active`, lee el ban de GoTrue en vivo), concesión de `auth.uid()` y AAL2 si el módulo lo exige. Devuelve `false` sin rol o con la cuenta suspendida y **lanza error si el módulo o la acción no existen** (`22023`), para que un nombre mal escrito falle en las pruebas.

**Alcance por sucursal:** los roles no se acotan por sucursal; el rol dice *qué* puede hacer un usuario y `user_branches` dice *dónde*. `has_branch_access(branch_id)` es un predicado sobre el llamante: `admin` alcanza todas las sucursales, el resto necesita una fila en `user_branches` y una cuenta suspendida nunca tiene acceso. No decide permisos. Las tablas de datos combinan ambos en RLS: `check_permission('<modulo>', 'read') and has_branch_access(branch_id)`. Sucursal inicial: Punto Sao Paulo (`punto-sao-paulo`), insertada por migración. Los clientes leen `branches` y `user_branches` (con `branches:read` y por pertenencia) y solo actualizan columnas descriptivas; crear o borrar sucursales y membresías es de servidor.

## 3. Cuentas

- **Primer administrador:** `scripts/dev-create-admin.sh` (solo local) crea la cuenta por la API de administración de GoTrue y llama a `create_user_profile` con rol `admin`. No depende de la invitación. Valores en `.env` (ver `.env.example`); sin contraseña definida genera una y la imprime una vez. Se niega a ejecutar contra una URL que no sea local.
- **Invitación:** pendiente (Edge Function `inviteUser` en `daiku-functions`). Reutilizará `create_user_profile`.
- **Suspensión:** ban en GoTrue; `_is_account_active` lo lee. Un ban impide renovar la sesión, pero el JWT vigente sigue válido hasta 1 h: por eso se lee en vivo.
- **Producción:** el primer admin se propone como SQL exacto y se ejecuta solo tras confirmación.

## 4. RLS

- Toda tabla de `public` lleva RLS; `anon` sin privilegios. Tras activar RLS se hace `REVOKE ALL` a `anon` y `authenticated` y se devuelve solo lo necesario.
- Toda policy lleva `to authenticated` y usa `(select auth.uid())` y `(select check_permission(...))` para evaluarse una vez por sentencia.
- Prohibido `USING (true)` en tablas internas y leer `user_metadata`.
- Vistas: `security_invoker`.
- Antes de activar RLS en una tabla en uso: contar las funciones que escriben ahí y no son `SECURITY DEFINER`; heredan el RLS del invocador.
- Realtime: la tabla debe estar en la publicación `supabase_realtime`.
- **Tablas de datos (patrón de `clients`):** `SELECT` y `UPDATE` de columnas concretas por RLS con `check_permission`; los `INSERT` van por RPC `SECURITY DEFINER` (el guardarraíl 3 prohíbe el `INSERT` directo); nada se borra, se archiva con `active = false`; lo que es un historial (comentarios) no tiene `UPDATE` ni `DELETE`. Un dato visible en todas las sucursales usa solo `check_permission`; el que depende de la sucursal suma `has_branch_access(branch_id)`.
- **Listados que pueden crecer:** PostgREST corta toda respuesta en `max_rows` (1000) sin avisar. Se paginan por cursor con una RPC (`search_clients`: orden `(name, id)`, pide `limit + 1` filas, tope de 100); un `OFFSET` o un tope silencioso pierde filas.

## 5. Funciones y RPC

- `SECURITY DEFINER` con `SET search_path = ''` y nombres calificados.
- **Pregunta obligatoria al crear una función: ¿quién puede ejecutarla?**
  - Solo otras funciones: prefijo `_`, sin grants a `anon` ni `authenticated` (`_is_account_active`, `_roles_of_user`).
  - Usuarios con un permiso: `check_permission` en la primera línea y `GRANT EXECUTE … TO authenticated`; entra en la lista blanca de los guardarraíles (`my_permissions`, `list_users`, `user_directory`).
  - **Directorio de usuarios:** `user_directory()` devuelve solo `user_id`, nombre, apellido y `active` (nunca correos) y se autoriza con `clients:read`, para que quien solo gestiona clientes pueda ver autores y elegir responsables sin tener `users:read`. `list_users` sigue siendo la vía de administración, con correos.
  - Solo servidor: `GRANT EXECUTE … TO service_role` únicamente (`create_user_profile`).
  - Cualquiera, con o sin sesión: casi nunca; con la razón escrita y un test.
  - Predicado de RLS (`has_branch_access`): ejecutable por `authenticated` porque las policies corren con los privilegios del llamante; solo responde sobre el propio usuario y está exento del guardarraíl 8.
  - Nada de funciones en expresiones de índice: PostgreSQL las evalúa con los privilegios de quien escribe la fila, y obligarían a dar `EXECUTE` a `authenticated`. La búsqueda de clientes indexa la columna `search_text`, mantenida por triggers `SECURITY DEFINER`, y `_search_key` queda cerrada.
- **Las funciones nacen cerradas.** La migración `close_default_privileges` quita `EXECUTE` a `PUBLIC`, `anon` y `authenticated` por defecto. Aun así, cada función termina con su `REVOKE`/`GRANT` explícito como segunda barrera.
- Errores como claves `snake_case` con `ERRCODE` `42501` (permiso) o `23514` (validación).

## 6. Edge Functions

Solo para lo que requiere `service_role`. `requirePermission(req, module, action)` en `_shared/` verifica el JWT, rechaza la llave pública y llama a `check_permission` con la sesión del llamante; `service_role` se usa después. Detalle en el repo `daiku-functions`.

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

**Verificado (2026-12-07, stack local):** reset desde cero con las cinco migraciones (acceso, sucursales, clientes y búsqueda de clientes); 143 pruebas pgTAP, entre ellas la búsqueda por palabras en cualquier orden, el mantenimiento de `search_text` al cambiar contactos o nombre y el recorrido por cursor de 120 clientes sin pérdidas ni repetidos, y un e2e de navegador con el frontend; antes, con las dos primeras migraciones: lint sin errores; 81 pruebas pgTAP (10 guardarraíles y 23 de sucursales); creación del admin con el script, login por contraseña con JWT real, `my_permissions` (4 permisos del admin) y `list_users` por PostgREST; `anon` recibe 401 en `my_permissions`; leer `role_permissions` directo con el JWT del admin da 403; repetir el script no duplica nada; con ese admin, `my_permissions` devuelve 6 permisos (incluye `branches`), `GET /branches` devuelve Punto Sao Paulo, la misma consulta sin sesión da 401 y un `POST /branches` con el JWT del admin da 403.

**Sin verificar:** ban real de GoTrue con la app (verificado solo en el repo de referencia); costo de la lectura en vivo con datos reales; Realtime con RLS por permiso; claves de firma del proyecto en la nube; SMTP de producción.
