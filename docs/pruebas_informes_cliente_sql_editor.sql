-- VERSIÓN PARA EL SQL EDITOR DE SUPABASE: pegar entero y pulsar Run.
-- Al final sale un mensaje en ROJO a propósito con el resumen;
-- al ser un error, deshace todos los datos de prueba.
-- =========================================================
-- PRUEBAS DE LOS INFORMES DEL CLIENTE (migración 066, D68)
--
-- Cliente C del Partner A con tres edificios: E1 y E2 con datos de octubre de 2026 y de 2025, E3 nuevo
-- (solo 2026). Un usuario del cliente con acceso a todo (MASTER), otro solo a E1 y un técnico del Partner B.
-- =========================================================
begin;
set search_path = public, extensions;

create temp table resultados (n serial, t text);
grant all on resultados to public;
grant all on sequence resultados_n_seq to public;
select plan(24);

insert into proveedores (id, codigo, nombre) values
  ('fe000000-0000-0000-0000-00000000000a', 'ICA', 'Partner informes A'),
  ('fe000000-0000-0000-0000-00000000000b', 'ICB', 'Partner informes B');
insert into clientes (id, codigo, nombre) values
  ('fe100000-0000-0000-0000-000000000001', 'ICC', 'Grupo de residencias'),
  ('fe100000-0000-0000-0000-000000000002', 'ICD', 'Otro cliente');
insert into proveedores_clientes (id_proveedor, id_cliente) values
  ('fe000000-0000-0000-0000-00000000000a', 'fe100000-0000-0000-0000-000000000001'),
  ('fe000000-0000-0000-0000-00000000000b', 'fe100000-0000-0000-0000-000000000002');
insert into edificios (id, id_cliente, codigo, nombre, zona_horaria, superficie_climatizada_m2) values
  ('fe200000-0000-0000-0000-000000000001', 'fe100000-0000-0000-0000-000000000001', 'IC1', 'Residencia Norte', 'Europe/Madrid', 1000),
  ('fe200000-0000-0000-0000-000000000002', 'fe100000-0000-0000-0000-000000000001', 'IC2', 'Residencia Sur', 'Europe/Madrid', 500),
  ('fe200000-0000-0000-0000-000000000003', 'fe100000-0000-0000-0000-000000000001', 'IC3', 'Centro de día', 'Europe/Madrid', 300),
  ('fe200000-0000-0000-0000-000000000009', 'fe100000-0000-0000-0000-000000000002', 'IC9', 'Oficinas', 'Europe/Madrid', 100);
insert into proveedores_edificios (id_proveedor, id_edificio) values
  ('fe000000-0000-0000-0000-00000000000a', 'fe200000-0000-0000-0000-000000000001'),
  ('fe000000-0000-0000-0000-00000000000a', 'fe200000-0000-0000-0000-000000000002'),
  ('fe000000-0000-0000-0000-00000000000a', 'fe200000-0000-0000-0000-000000000003'),
  ('fe000000-0000-0000-0000-00000000000b', 'fe200000-0000-0000-0000-000000000009');

-- Octubre de 2026: E1 100 kWh/día de electricidad y 20 de gas; E2 50 kWh/día y 30 kWh/día de FV (10 exportados);
-- E3 40 kWh/día. Octubre de 2025: E1 80 y E2 50 (E3 no existía). Agua 2 m³/día en E1.
insert into resumenes_diarios (id_edificio, fecha, indicador, valor, completo, origen)
select x.ed::uuid, d::date, x.ind, x.v, true, 'MOTOR'
from generate_series('2026-10-01'::date, '2026-10-31'::date, interval '1 day') d,
     (values ('fe200000-0000-0000-0000-000000000001', 'CONSUMO_ELECTRICIDAD', 100.0), ('fe200000-0000-0000-0000-000000000001', 'CONSUMO_GAS', 20.0),
             ('fe200000-0000-0000-0000-000000000001', 'CONSUMO_AGUA', 2.0),
             ('fe200000-0000-0000-0000-000000000002', 'CONSUMO_ELECTRICIDAD', 50.0), ('fe200000-0000-0000-0000-000000000002', 'GENERACION_FOTOVOLTAICA', 30.0),
             ('fe200000-0000-0000-0000-000000000002', 'ELECTRICIDAD_EXPORTADA', 10.0),
             ('fe200000-0000-0000-0000-000000000003', 'CONSUMO_ELECTRICIDAD', 40.0)) x(ed, ind, v);
insert into resumenes_diarios (id_edificio, fecha, indicador, valor, completo, origen)
select x.ed::uuid, d::date, 'CONSUMO_ELECTRICIDAD', x.v, true, 'MOTOR'
from generate_series('2025-10-01'::date, '2025-10-31'::date, interval '1 day') d,
     (values ('fe200000-0000-0000-0000-000000000001', 80.0), ('fe200000-0000-0000-0000-000000000002', 50.0)) x(ed, v);
-- Disponibilidad de datos: E1 al 100 %, E2 al 80 %
insert into indicadores_diarios (id_edificio, fecha, indicador, num, den, muestras)
select x.ed::uuid, d::date, 'DATOS_DISPONIBILIDAD', x.n, 96, 96
from generate_series('2026-10-01'::date, '2026-10-31'::date, interval '1 day') d,
     (values ('fe200000-0000-0000-0000-000000000001', 96.0), ('fe200000-0000-0000-0000-000000000002', 76.8)) x(ed, n);

-- Usuarios
insert into auth.users (id, email) values
  ('e9e00000-0000-0000-0000-000000000001', 'master@ic.test'), ('e9e00000-0000-0000-0000-000000000002', 'e1@ic.test'),
  ('e9e00000-0000-0000-0000-000000000003', 'tecb@ic.test'), ('e9e00000-0000-0000-0000-000000000004', 'teca@ic.test');
insert into usuarios (id, auth_user_id, nombre, email, id_rol)
select x.id::uuid, x.auth::uuid, x.nom, x.mail, r.id
from (values ('fe900000-0000-0000-0000-000000000001', 'e9e00000-0000-0000-0000-000000000001', 'Directora', 'master@ic.test', 'USUARIO_CLIENTE'),
             ('fe900000-0000-0000-0000-000000000002', 'e9e00000-0000-0000-0000-000000000002', 'Encargado E1', 'e1@ic.test', 'USUARIO_CLIENTE'),
             ('fe900000-0000-0000-0000-000000000003', 'e9e00000-0000-0000-0000-000000000003', 'Técnico B', 'tecb@ic.test', 'TECNICO_PARTNER'),
             ('fe900000-0000-0000-0000-000000000004', 'e9e00000-0000-0000-0000-000000000004', 'Técnica A', 'teca@ic.test', 'TECNICO_PARTNER'))
     x(id, auth, nom, mail, rol)
join roles r on r.codigo = x.rol;
insert into usuarios_clientes (id_usuario, id_cliente, tipo_alcance) values
  ('fe900000-0000-0000-0000-000000000001', 'fe100000-0000-0000-0000-000000000001', 'MASTER'),
  ('fe900000-0000-0000-0000-000000000002', 'fe100000-0000-0000-0000-000000000001', 'RESTRINGIDO');
insert into usuarios_edificios (id_usuario, id_edificio) values ('fe900000-0000-0000-0000-000000000002', 'fe200000-0000-0000-0000-000000000001');
insert into usuarios_partners (id_usuario, id_proveedor) values
  ('fe900000-0000-0000-0000-000000000003', 'fe000000-0000-0000-0000-00000000000b'),
  ('fe900000-0000-0000-0000-000000000004', 'fe000000-0000-0000-0000-00000000000a');
create function pg_temp.login(p_auth uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_auth, 'role', 'authenticated', 'aal', 'aal2',
                    'session_id', gen_random_uuid())::text, true);
$$;

-- 1. Automático mensual (el día 1, todos los edificios del cliente)
-- (en una base con otros clientes, como la de demostración, también se generan los suyos: se mira solo este)
select public.preparar_informes(date '2026-11-01');
insert into resultados (t) select ok(exists (select 1 from informes_cliente where id_cliente = 'fe100000-0000-0000-0000-000000000001' and tipo = 'MENSUAL'
                  and desde = '2026-10-01' and hasta = '2026-10-31'), 'El día 1 se genera el mensual del cliente (octubre)');
create function pg_temp.mensual() returns jsonb language sql as $$
  select datos from informes_cliente where id_cliente = 'fe100000-0000-0000-0000-000000000001' and tipo = 'MENSUAL' and desde = '2026-10-01';
$$;
insert into resultados (t) select is((select cardinality(edificios) from informes_cliente where id_cliente = 'fe100000-0000-0000-0000-000000000001' and tipo = 'MENSUAL'), 3,
  'Con sus tres edificios');
insert into resultados (t) select is((pg_temp.mensual()->'totales'->'actual'->>'energia')::numeric, 7130::numeric,
  'Energía del conjunto = electricidad 5.890 + gas 620 + renovable autoconsumida 620 = 7.130 kWh');
insert into resultados (t) select is((pg_temp.mensual()->'totales'->'actual'->>'electricidad')::numeric, 5890::numeric, 'Electricidad = 190 × 31');
insert into resultados (t) select is((pg_temp.mensual()->'totales'->'actual'->>'renovable_consumida')::numeric, 620::numeric, 'Renovable autoconsumida = (30 − 10) × 31');
insert into resultados (t) select is(round((pg_temp.mensual()->'totales'->'actual'->>'tco2_evitadas')::numeric, 4), round(930 * 0.183 / 1000, 4),
  'Evitadas = 930 kWh de FV × 0,183 / 1000');
insert into resultados (t) select is((pg_temp.mensual()->'totales'->'anio_anterior'->>'edificios')::int, 2, 'La comparación con el año pasado solo usa los 2 edificios con datos');
insert into resultados (t) select is((pg_temp.mensual()->'totales'->'anio_anterior'->'valor'->>'electricidad')::numeric, 4030::numeric,
  'Octubre de 2025 de esos dos: (80 + 50) × 31');
insert into resultados (t) select is((pg_temp.mensual()->'totales'->'anio_anterior'->'actual'->>'electricidad')::numeric, 4650::numeric,
  'Frente a su octubre de 2026: (100 + 50) × 31 (sin el edificio nuevo)');
insert into resultados (t) select is(jsonb_array_length(pg_temp.mensual()->'diario'), 31, 'Consumo por día del conjunto');
insert into resultados (t) select is((pg_temp.mensual()->'diario'->0->>'electricidad')::numeric, 190::numeric, 'Cada día, la suma de los edificios');
insert into resultados (t) select is(round((pg_temp.mensual()->'edificios'->0->>'kwh_m2')::numeric, 2), 4.13::numeric,
  'Tabla por edificio (por nombre): el centro de día, 1.240 kWh / 300 m²');
insert into resultados (t) select is(round((pg_temp.mensual()->'datos'->>'pct_datos')::numeric, 1), 90.0::numeric, 'Datos del conjunto: 90 %');
insert into resultados (t) select is(pg_temp.mensual()->'datos'->'con_huecos'->0->>'edificio', 'Residencia Sur', 'Y el edificio con huecos');

-- 2. Lo ven los usuarios con acceso a todos sus edificios
select pg_temp.login('e9e00000-0000-0000-0000-000000000001');
set local role authenticated;
insert into resultados (t) select is((select count(*) from informes_cliente), 1::bigint, 'La directora (todo el cliente) ve el informe');
reset role;
select pg_temp.login('e9e00000-0000-0000-0000-000000000002');
set local role authenticated;
insert into resultados (t) select is((select count(*) from informes_cliente), 0::bigint, 'El encargado de E1 NO ve un informe con edificios a los que no tiene acceso');

-- 3. A demanda
insert into resultados (t) select lives_ok($$ select generar_informe_cliente('fe100000-0000-0000-0000-000000000001', array['fe200000-0000-0000-0000-000000000001']::uuid[],
                                               '2026-10-01', '2026-10-15', 'Solo la residencia norte') $$,
  'El encargado de E1 genera un informe con su edificio');
insert into resultados (t) select is((select titulo from informes_cliente where tipo = 'PERSONALIZADO'), 'Solo la residencia norte', 'Y lo ve');
insert into resultados (t) select throws_ok($$ select generar_informe_cliente('fe100000-0000-0000-0000-000000000001',
                    array['fe200000-0000-0000-0000-000000000001', 'fe200000-0000-0000-0000-000000000002']::uuid[], '2026-10-01', '2026-10-31') $$,
  '42501', null, 'Pero NO con edificios a los que no tiene acceso');
insert into resultados (t) select throws_ok($$ select generar_informe_cliente('fe100000-0000-0000-0000-000000000001', array['fe200000-0000-0000-0000-000000000001']::uuid[],
                    '2025-01-01', '2026-10-31') $$, '22023', null, 'Ni de más de un año');
reset role;

select pg_temp.login('e9e00000-0000-0000-0000-000000000003');
set local role authenticated;
insert into resultados (t) select throws_ok($$ select generar_informe_cliente('fe100000-0000-0000-0000-000000000001', array['fe200000-0000-0000-0000-000000000001']::uuid[],
                    '2026-10-01', '2026-10-31') $$, '42501', null, 'El Partner B NO genera informes de un cliente que no es suyo');
insert into resultados (t) select is((select count(*) from informes_cliente), 0::bigint, 'Ni los ve');
reset role;

-- 4. Destinatarios y email (Partner A)
select pg_temp.login('e9e00000-0000-0000-0000-000000000004');
set local role authenticated;
insert into resultados (t) select is((select count(*) from destinatarios_informes_cliente('fe100000-0000-0000-0000-000000000001') where id = 'fe900000-0000-0000-0000-000000000002'),
  0::bigint, 'El encargado de un solo edificio no puede recibir el informe de todo el cliente');
insert into resultados (t) select lives_ok($$ select guardar_destinatarios_informes_cliente('fe100000-0000-0000-0000-000000000001',
                     '{}', array['fe900000-0000-0000-0000-000000000001']::uuid[]);
                   select enviar_informe_cliente((select id from informes_cliente where tipo = 'MENSUAL')) $$,
  'El Partner elige a la directora para el mensual y lo envía');
reset role;

do $$
declare v_total int; v_fallos int; v_detalle text;
begin
  select count(*), count(*) filter (where t like 'not ok%'),
         string_agg(split_part(t, E'
', 1), E'
' order by n) filter (where t like 'not ok%')
    into v_total, v_fallos, v_detalle from resultados;
  if v_fallos = 0 and v_total = 24 then
    raise exception 'RESULTADO: % de 24 pruebas OK. Todo correcto (los datos de prueba se han deshecho).', v_total;
  else
    raise exception E'RESULTADO: % pruebas ejecutadas, % FALLAN:
%', v_total, v_fallos, coalesce(v_detalle, '(faltan pruebas)');
  end if;
end;
$$;
