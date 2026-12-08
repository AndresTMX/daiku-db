-- Datos de desarrollo local. Se aplican en `supabase db reset`. Nunca datos reales: el repo es público.
--
-- Todo es ficticio: nombres inventados, teléfonos 55 5550 xxxx, correos @example.com (dominio reservado) y calles
-- genéricas. Los enlaces de Maps son búsquedas por colonia, no por un domicilio real.
--
-- CLIENTES (2 por tipo; ids d0000000-…-0000000000NN, el script `dev-create-admin.sh` los reconoce por ese prefijo):
--   individual  01 Mariana Solís Treviño        casa; titular y cónyuge
--               02 Héctor Barragán Olvera       departamento; titular, hermana y diseñadora
--   company     03 Estudio Cardinal S.A. de C.V. oficina y bodega; administradora, empleado de obra y cuentas por pagar
--               04 Clínica Dental Aurora S.C.   consultorio; titular y recepción; incluye un domicilio archivado
--   developer   05 Grupo Inmobiliario Altamira  corporativo y obra; administrador, residente y tesorería
--               06 Vértice Desarrollos S.A.P.I. showroom y obra; administradora y contratista; incluye un contacto archivado
--
-- Los autores de los comentarios y los responsables quedan en NULL: el admin local aún no existe cuando corre el seed.
-- `dev-create-admin.sh` se los asigna al crearse. Las fechas son relativas a now() para que el historial se vea reciente.

-- 1. Clientes -----------------------------------------------------------------------------------------------------------
insert into public.clients (id, kind, name) values
  ('d0000000-0000-0000-0000-000000000001', 'individual', 'Mariana Solís Treviño'),
  ('d0000000-0000-0000-0000-000000000002', 'individual', 'Héctor Barragán Olvera'),
  ('d0000000-0000-0000-0000-000000000003', 'company',    'Estudio Cardinal S.A. de C.V.'),
  ('d0000000-0000-0000-0000-000000000004', 'company',    'Clínica Dental Aurora S.C.'),
  ('d0000000-0000-0000-0000-000000000005', 'developer',  'Grupo Inmobiliario Altamira'),
  ('d0000000-0000-0000-0000-000000000006', 'developer',  'Vértice Desarrollos S.A.P.I.');

-- 2. Contactos ----------------------------------------------------------------------------------------------------------
-- roles: decides (decide), pays (paga), receives (recibe en sitio). Un contacto principal activo por cliente.
insert into public.client_contacts (client_id, name, phone, email, roles, relationship, is_primary, active) values
  -- 01 Mariana
  ('d0000000-0000-0000-0000-000000000001', 'Mariana Solís Treviño', '55 5550 0101', 'mariana.solis@example.com', '{decides,pays}',  'owner',  true,  true),
  ('d0000000-0000-0000-0000-000000000001', 'Rodrigo Aguirre',       '55 5550 0102', 'rodrigo.aguirre@example.com', '{receives}',     'spouse', false, true),
  -- 02 Héctor
  ('d0000000-0000-0000-0000-000000000002', 'Héctor Barragán Olvera', '55 5550 0201', 'hector.barragan@example.com', '{decides,pays}', 'owner',    true,  true),
  ('d0000000-0000-0000-0000-000000000002', 'Lucía Barragán Olvera',  '55 5550 0202', 'lucia.barragan@example.com',  '{receives}',    'family',   false, true),
  ('d0000000-0000-0000-0000-000000000002', 'Paola Ibarra Cuéllar',   '55 5550 0203', 'paola.ibarra@example.com',    '{}',            'designer', false, true),
  -- 03 Estudio Cardinal
  ('d0000000-0000-0000-0000-000000000003', 'Verónica Lara Echeverría', '55 5550 0301', 'veronica.lara@example.com', '{decides}',  'manager',  true,  true),
  ('d0000000-0000-0000-0000-000000000003', 'Iván Duarte Salgado',      '55 5550 0302', 'ivan.duarte@example.com',   '{receives}', 'employee', false, true),
  ('d0000000-0000-0000-0000-000000000003', 'Marcela Nieto Pardo',      '55 5550 0303', 'marcela.nieto@example.com', '{pays}',     'employee', false, true),
  -- 04 Clínica Dental Aurora
  ('d0000000-0000-0000-0000-000000000004', 'Dr. Emilio Aranda Vidal', '55 5550 0401', 'emilio.aranda@example.com', '{decides,pays}', 'owner',    true,  true),
  ('d0000000-0000-0000-0000-000000000004', 'Alma Cortés Ruiz',        '55 5550 0402', 'alma.cortes@example.com',   '{receives}',     'employee', false, true),
  -- 05 Grupo Inmobiliario Altamira
  ('d0000000-0000-0000-0000-000000000005', 'Fernando Quiroz Medina', '55 5550 0501', 'fernando.quiroz@example.com', '{decides}',  'manager',    true,  true),
  ('d0000000-0000-0000-0000-000000000005', 'Daniela Reyes Camacho',  '55 5550 0502', 'daniela.reyes@example.com',   '{receives}', 'contractor', false, true),
  ('d0000000-0000-0000-0000-000000000005', 'Jorge Mena Ibáñez',      '55 5550 0503', 'jorge.mena@example.com',      '{pays}',     'employee',   false, true),
  -- 06 Vértice Desarrollos
  ('d0000000-0000-0000-0000-000000000006', 'Ana Karen Pineda Soto', '55 5550 0601', 'anakaren.pineda@example.com', '{decides,pays}', 'manager',    true,  true),
  ('d0000000-0000-0000-0000-000000000006', 'Ulises Montoya Paz',    '55 5550 0602', 'ulises.montoya@example.com',  '{receives}',     'contractor', false, true),
  ('d0000000-0000-0000-0000-000000000006', 'Brenda Ochoa Lemus',    '55 5550 0603', 'brenda.ochoa@example.com',    '{}',             'employee',   false, false);

-- 3. Domicilios ---------------------------------------------------------------------------------------------------------
insert into public.client_addresses (client_id, label, street, exterior_number, interior_number, neighborhood, city, state, postal_code, reference, maps_url, active) values
  ('d0000000-0000-0000-0000-000000000001', 'Casa', 'Calle Jacarandas', '48', null, 'Coyoacán', 'Ciudad de México', 'CDMX', '04000',
    'Casa de dos niveles con portón negro; estacionamiento en la calle.',
    'https://www.google.com/maps/search/?api=1&query=Coyoac%C3%A1n+Ciudad+de+M%C3%A9xico', true),
  ('d0000000-0000-0000-0000-000000000002', 'Departamento', 'Calle Orizaba', '112', '502', 'Roma Norte', 'Ciudad de México', 'CDMX', '06700',
    'Edificio con interfón; pedir acceso a Lucía si Héctor no está.',
    'https://www.google.com/maps/search/?api=1&query=Roma+Norte+Ciudad+de+M%C3%A9xico', true),
  ('d0000000-0000-0000-0000-000000000003', 'Oficina', 'Avenida Insurgentes Sur', '1450', 'Piso 6', 'Del Valle', 'Ciudad de México', 'CDMX', '03100',
    'Torre con recepción; registrar visita con identificación.',
    'https://www.google.com/maps/search/?api=1&query=Del+Valle+Ciudad+de+M%C3%A9xico', true),
  ('d0000000-0000-0000-0000-000000000003', 'Bodega', 'Calle Norte 45', '210', null, 'Industrial Vallejo', 'Ciudad de México', 'CDMX', '02300',
    'Acceso por la puerta lateral; horario de carga de 8:00 a 14:00.',
    null, true),
  ('d0000000-0000-0000-0000-000000000004', 'Consultorio', 'Calle Campos Elíseos', '230', 'Local 3', 'Polanco', 'Ciudad de México', 'CDMX', '11560',
    'Planta baja, junto a la farmacia.',
    'https://www.google.com/maps/search/?api=1&query=Polanco+Ciudad+de+M%C3%A9xico', true),
  ('d0000000-0000-0000-0000-000000000004', 'Local anterior', 'Avenida Universidad', '1200', null, 'Santa Cruz Atoyac', 'Ciudad de México', 'CDMX', '03310',
    'Ya no se usa; se conserva por el historial.',
    null, false),
  ('d0000000-0000-0000-0000-000000000005', 'Oficinas corporativas', 'Boulevard Bernardo Quintana', '3900', 'Piso 12', 'Centro Sur', 'Santiago de Querétaro', 'Querétaro', '76090',
    'Edificio de cristal azul; estacionamiento para visitas en el sótano 1.',
    'https://www.google.com/maps/search/?api=1&query=Centro+Sur+Quer%C3%A9taro', true),
  ('d0000000-0000-0000-0000-000000000005', 'Obra Torre Altamira Norte', 'Carretera a Juriquilla', 'S/N', null, 'Juriquilla', 'Santiago de Querétaro', 'Querétaro', '76230',
    'Acceso por la caseta de vigilancia; casco y chaleco obligatorios.',
    'https://www.google.com/maps/search/?api=1&query=Juriquilla+Quer%C3%A9taro', true),
  ('d0000000-0000-0000-0000-000000000006', 'Showroom', 'Avenida Chapultepec', '480', null, 'Americana', 'Guadalajara', 'Jalisco', '44160',
    'Local en esquina con vitrina grande.',
    'https://www.google.com/maps/search/?api=1&query=Americana+Guadalajara', true),
  ('d0000000-0000-0000-0000-000000000006', 'Obra Residencial Vértice Lomas', 'Camino a la Cumbre', 'S/N', null, 'Lomas de Zapopan', 'Zapopan', 'Jalisco', '45130',
    'Terracería los últimos 300 m; entrar por el acceso de materiales.',
    'https://www.google.com/maps/search/?api=1&query=Zapopan+Jalisco', true);

-- 4. Comentarios (historial; categorías: general, preferences, logistics) -------------------------------------------------
insert into public.client_comments (client_id, category, body, created_at) values
  ('d0000000-0000-0000-0000-000000000001', 'preferences', 'Prefiere llamadas por la tarde y mensajes por WhatsApp para confirmar citas.', now() - interval '12 days'),
  ('d0000000-0000-0000-0000-000000000001', 'logistics',   'Las visitas deben agendarse cuando Rodrigo esté en casa: ella trabaja fuera por las mañanas.', now() - interval '11 days'),
  ('d0000000-0000-0000-0000-000000000001', 'general',     'Busca remodelar cocina y baño principal; quiere ver dos propuestas antes de decidir.', now() - interval '9 days'),
  ('d0000000-0000-0000-0000-000000000002', 'general',     'Llegó por recomendación de su diseñadora; el proyecto ya tiene planos de distribución.', now() - interval '20 days'),
  ('d0000000-0000-0000-0000-000000000002', 'logistics',   'El edificio no permite obra entre semana después de las 18:00 ni en sábado.', now() - interval '19 days'),
  ('d0000000-0000-0000-0000-000000000002', 'preferences', 'Prefiere correo para los presupuestos y que Paola esté copiada.', now() - interval '18 days'),
  ('d0000000-0000-0000-0000-000000000003', 'general',     'Renovación de la oficina por etapas: primero sala de juntas y área abierta.', now() - interval '30 days'),
  ('d0000000-0000-0000-0000-000000000003', 'logistics',   'La oficina opera de lunes a viernes; los trabajos ruidosos deben ser después de las 17:00.', now() - interval '29 days'),
  ('d0000000-0000-0000-0000-000000000003', 'preferences', 'Facturación: Marcela pide la factura por etapa terminada, no por anticipos.', now() - interval '25 days'),
  ('d0000000-0000-0000-0000-000000000004', 'general',     'Cambió de local; el consultorio nuevo requiere instalación de aire y gabinetes a medida.', now() - interval '45 days'),
  ('d0000000-0000-0000-0000-000000000004', 'logistics',   'El consultorio atiende pacientes de martes a sábado: la obra debe ir domingo y lunes.', now() - interval '44 days'),
  ('d0000000-0000-0000-0000-000000000005', 'general',     'Desarrollo de 48 departamentos; buscan un proveedor para acabados de áreas comunes.', now() - interval '60 days'),
  ('d0000000-0000-0000-0000-000000000005', 'logistics',   'Para entrar a la obra se pide el alta del personal con anticipo de dos días hábiles.', now() - interval '58 days'),
  ('d0000000-0000-0000-0000-000000000005', 'preferences', 'Fernando decide, pero toda cotización va con copia a Jorge para el trámite de pago.', now() - interval '55 days'),
  ('d0000000-0000-0000-0000-000000000006', 'general',     'Segunda etapa de un fraccionamiento; ya trabajan con otro proveedor en la primera.', now() - interval '35 days'),
  ('d0000000-0000-0000-0000-000000000006', 'logistics',   'Ulises recibe en obra de 7:00 a 15:00; fuera de ese horario no hay quien abra.', now() - interval '34 days'),
  ('d0000000-0000-0000-0000-000000000006', 'preferences', 'Brenda ya no trabaja ahí; todo se trata con Ana Karen.', now() - interval '10 days');

-- 5. Sucursales y proyectos (ids e0000000-…-000000000NN; `dev-create-admin.sh` también les asigna responsable) ---------------
-- Siete proyectos sobre los clientes de arriba, en distintas etapas y con distinta antigüedad para probar el listado:
--   01 cocina y baño (Mariana)        visit_scheduled, hoy-3 d   visita próxima
--   02 departamento Roma (Héctor)     quoted,          hace 16 d   sin movimiento (umbral 14 d)
--   03 oficina por etapas (Cardinal)  in_progress,     hace 20 d   sin movimiento, proyecto activo
--   04 consultorio (Aurora)           visited,         hace 3 d
--   05 áreas comunes Altamira         accepted,        hace 5 d    Querétaro
--   06 residencial Vértice Lomas      new,             hace 1 d    Guadalajara
--   07 showroom Vértice               lost,            hace 40 d
insert into public.branches (id, code, name, address, timezone) values
  ('f0000000-0000-0000-0000-000000000001', 'cdmx',        'Matriz CDMX',    'Ciudad de México', 'America/Mexico_City'),
  ('f0000000-0000-0000-0000-000000000002', 'queretaro',   'Sucursal Querétaro', 'Santiago de Querétaro', 'America/Mexico_City'),
  ('f0000000-0000-0000-0000-000000000003', 'guadalajara', 'Sucursal Guadalajara', 'Guadalajara', 'America/Mexico_City');

insert into public.projects (id, branch_id, client_id, name, description, address_id, status_code, status_changed_at, created_at) values
  ('e0000000-0000-0000-0000-000000000001', 'f0000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000001',
    'Remodelación de cocina y baño', 'Cocina con isla central y baño principal; dos propuestas de acabados.',
    (select id from public.client_addresses where client_id = 'd0000000-0000-0000-0000-000000000001' and label = 'Casa'),
    'visit_scheduled', now() - interval '3 days', now() - interval '3 days'),
  ('e0000000-0000-0000-0000-000000000002', 'f0000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000002',
    'Remodelación de departamento', 'Redistribución de sala y cocina abierta; ya hay planos.',
    (select id from public.client_addresses where client_id = 'd0000000-0000-0000-0000-000000000002' and label = 'Departamento'),
    'quoted', now() - interval '16 days', now() - interval '25 days'),
  ('e0000000-0000-0000-0000-000000000003', 'f0000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000003',
    'Renovación de oficina, primera etapa', 'Sala de juntas y área abierta; trabajos ruidosos después de las 17:00.',
    (select id from public.client_addresses where client_id = 'd0000000-0000-0000-0000-000000000003' and label = 'Oficina'),
    'in_progress', now() - interval '20 days', now() - interval '45 days'),
  ('e0000000-0000-0000-0000-000000000004', 'f0000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000004',
    'Consultorio nuevo: aire y gabinetes', 'Instalación de aire acondicionado y gabinetes a medida; obra en domingo y lunes.',
    (select id from public.client_addresses where client_id = 'd0000000-0000-0000-0000-000000000004' and label = 'Consultorio'),
    'visited', now() - interval '3 days', now() - interval '10 days'),
  ('e0000000-0000-0000-0000-000000000005', 'f0000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000005',
    'Torre Altamira Norte: áreas comunes', 'Acabados de áreas comunes de un desarrollo de 48 departamentos.',
    (select id from public.client_addresses where client_id = 'd0000000-0000-0000-0000-000000000005' and label like 'Obra%'),
    'accepted', now() - interval '5 days', now() - interval '30 days'),
  ('e0000000-0000-0000-0000-000000000006', 'f0000000-0000-0000-0000-000000000003', 'd0000000-0000-0000-0000-000000000006',
    'Residencial Vértice Lomas, etapa 2', 'Segunda etapa del fraccionamiento; acceso de materiales por la terracería.',
    (select id from public.client_addresses where client_id = 'd0000000-0000-0000-0000-000000000006' and label like 'Obra%'),
    'new', now() - interval '1 day', now() - interval '1 day'),
  ('e0000000-0000-0000-0000-000000000007', 'f0000000-0000-0000-0000-000000000003', 'd0000000-0000-0000-0000-000000000006',
    'Showroom Vértice', 'Adecuación del showroom; el cliente decidió posponerla.',
    (select id from public.client_addresses where client_id = 'd0000000-0000-0000-0000-000000000006' and label = 'Showroom'),
    'lost', now() - interval '40 days', now() - interval '60 days');

-- Historial: el alta y los pasos hasta el estatus actual (from_code null = alta).
insert into public.project_status_history (project_id, from_code, to_code, reason, changed_at) values
  ('e0000000-0000-0000-0000-000000000001', null,              'visit_scheduled', 'created', now() - interval '3 days'),
  ('e0000000-0000-0000-0000-000000000002', null,              'new',             'created', now() - interval '25 days'),
  ('e0000000-0000-0000-0000-000000000002', 'new',             'visit_scheduled', null,      now() - interval '23 days'),
  ('e0000000-0000-0000-0000-000000000002', 'visit_scheduled','visited',         null,      now() - interval '20 days'),
  ('e0000000-0000-0000-0000-000000000002', 'visited',         'quoted',          null,      now() - interval '16 days'),
  ('e0000000-0000-0000-0000-000000000003', null,              'new',             'created', now() - interval '45 days'),
  ('e0000000-0000-0000-0000-000000000003', 'new',             'visited',         null,      now() - interval '40 days'),
  ('e0000000-0000-0000-0000-000000000003', 'visited',         'quoted',          null,      now() - interval '35 days'),
  ('e0000000-0000-0000-0000-000000000003', 'quoted',          'accepted',        null,      now() - interval '28 days'),
  ('e0000000-0000-0000-0000-000000000003', 'accepted',        'in_progress',     null,      now() - interval '20 days'),
  ('e0000000-0000-0000-0000-000000000004', null,              'visit_scheduled', 'created', now() - interval '10 days'),
  ('e0000000-0000-0000-0000-000000000004', 'visit_scheduled', 'visited',         null,      now() - interval '3 days'),
  ('e0000000-0000-0000-0000-000000000005', null,              'new',             'created', now() - interval '30 days'),
  ('e0000000-0000-0000-0000-000000000005', 'new',             'quoted',          null,      now() - interval '15 days'),
  ('e0000000-0000-0000-0000-000000000005', 'quoted',          'accepted',        null,      now() - interval '5 days'),
  ('e0000000-0000-0000-0000-000000000006', null,              'new',             'created', now() - interval '1 day'),
  ('e0000000-0000-0000-0000-000000000007', null,              'new',             'created', now() - interval '60 days'),
  ('e0000000-0000-0000-0000-000000000007', 'new',             'quoted',          null,      now() - interval '50 days'),
  ('e0000000-0000-0000-0000-000000000007', 'quoted',          'lost',            'El cliente pospuso la obra', now() - interval '40 days');

-- Levantamientos: uno próximo (01) y dos ya realizados (02, 04). Sin responsable hasta que exista el admin local.
insert into public.project_visits (project_id, client_id, starts_at, ends_at, address_id, contact_id, status)
select p.id, p.client_id, v.starts_at, v.starts_at + interval '1 hour', p.address_id,
  (select id from public.client_contacts k where k.client_id = p.client_id and k.is_primary), v.status
from public.projects p
join (values
  ('e0000000-0000-0000-0000-000000000001'::uuid, now() + interval '2 days', 'scheduled'),
  ('e0000000-0000-0000-0000-000000000002'::uuid, now() - interval '20 days', 'done'),
  ('e0000000-0000-0000-0000-000000000004'::uuid, now() - interval '3 days', 'done')
) as v(project_id, starts_at, status) on v.project_id = p.id;
