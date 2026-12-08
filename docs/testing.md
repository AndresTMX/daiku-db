# Pruebas de la BD (pgTAP)

Política y estructura de pruebas del esquema. Las pruebas de Edge Functions y del frontend viven en sus repos.

## 1. Principios

1. **Se prueba el contrato de seguridad y las invariantes del esquema**, no Postgres ni Supabase.
2. **Lo denegado se prueba siempre.** Casi todos los fallos de seguridad están en lo que nadie comprobó que fallara.
3. **Las pruebas viajan con el cambio.** Una migración o RPC nueva se commitea junto con sus tests.
4. **Un bug corregido empieza con una prueba que lo reproduce.**
5. Una prueba no depende de filas que ya existan en la BD local (hay cuentas reales, como el admin) ni deja datos tras de sí.

## 2. Cómo se ejecutan

`supabase test db` contra el stack local. Cada archivo corre en su propia transacción con `rollback`. Los roles se simulan con `set local role` y `request.jwt.claims`, lo mismo que PostgREST entrega a `auth.uid()`.

| Capa | Qué comprueba | Dónde |
|---|---|---|
| **Guardarraíles** | Reglas sobre **todo** el esquema, para que una migración futura no pueda olvidarlas | `00_guardrails.test.sql` |
| **Matriz de autorización** | `check_permission` según actor: sin permiso, rol, permiso directo, suspendido, `aal1` contra `aal2` | `functions/check_permission.test.sql` |
| **RLS por tabla** | Qué puede hacer cada actor en select, insert, update y delete, permitido y denegado | `tables/<tabla>.test.sql` |
| **Contrato de cada RPC** | Ver abajo | `functions/<rpc>.test.sql` |
| **Catálogo** | Claves foráneas `RESTRICT`, módulos y roles inexistentes | `tables/catalog.test.sql` |

## 3. Contrato de cada RPC

Los casos de denegación no son opcionales:

1. `anon` no puede ejecutarla.
2. Un autenticado sin permiso recibe `42501 permission_denied`.
3. Con el permiso devuelve lo esperado (columnas, filas, tipos).
4. Un usuario suspendido es denegado.
5. Si el módulo exige `aal2`, con `aal1` es denegado.
6. Las entradas inválidas devuelven el código documentado (`22023`, `23514`…).
7. Si escribe, **la denegación no deja efectos**: se comprueba que la tabla no cambió.
8. Las restricciones de datos funcionan (rol obligatorio, FK `RESTRICT`…).

## 4. Guardarraíles

Los 10 de `00_guardrails.test.sql`; cuando uno falla, el diagnóstico nombra el objeto culpable.

1. Toda tabla de `public` tiene RLS.
2. `anon` no tiene privilegios sobre ninguna tabla o vista.
3. `authenticated` no inserta, borra ni trunca ninguna tabla (las escrituras van por RPC o `service_role`).
4. `authenticated` solo toca las tablas de la lista blanca (`profiles`, `branches`, `user_branches`, más las tablas de clientes, incluido el catálogo `client_contact_relationships`, y las de proyectos: `projects`, `project_statuses`, `project_status_history` y `project_visits`).
5. Ninguna función de `public` es ejecutable por `anon`.
6. `authenticated` solo ejecuta las RPC de la lista blanca (`check_permission`, `my_permissions`, `list_users`, `user_directory`, `has_branch_access`, `list_roles`, `list_roles_overview`, más las RPC de clientes y de proyectos: `create_prospect`, `search_projects`).
7. Toda función `SECURITY DEFINER` fija su `search_path`.
8. Toda RPC ejecutable por `authenticated` llama a `check_permission`, salvo los predicados de RLS (`has_branch_access`); heurística: busca el texto en su cuerpo.
9. Toda vista de `public` es `security_invoker`.
10. Una función creada sin grants nace cerrada (privilegios por defecto, migración `close_default_privileges`).

Las listas blancas son deliberadas: **exponer una RPC o una tabla nueva a los clientes exige editar el test en el mismo commit**; ese es el punto de revisión. Al sumar una tabla, se añade a la regla 4.

## 5. Estructura de archivos

```
supabase/tests/database/
  00_guardrails.test.sql
  _support/helpers.inc       pg_temp.u(n) (ids de usuario) y pg_temp.run(rol, uid, aal, sql)
  _support/fixtures.inc      usuarios, roles y módulo de prueba (con su leyenda)
  functions/<rpc>.test.sql
  tables/<tabla>.test.sql
```

- Cada test abre así: `begin; \ir ../_support/helpers.inc  select plan(n);  \ir ../_support/fixtures.inc`. Los helpers son temporales (`pg_temp`): no se instala nada en la BD.
- Un test que necesita más datos los inserta él mismo y los borra. Los conteos esperados se derivan del catálogo o se filtran por los ids de los fixtures, no se escriben fijos.

## 6. Proceso

1. Test primero: escribirlo y verlo fallar.
2. Escribir la migración (`supabase migration new <nombre>`). Una migración aplicada no se edita.
3. `supabase db reset` (comprueba que todo aplica desde cero), `supabase db lint` y `supabase test db`.
4. Commit con migración, pruebas y documentación del cambio.
