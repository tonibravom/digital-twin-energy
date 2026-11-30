-- VERSIÓN PARA EL SQL EDITOR DE SUPABASE: pegar entero y pulsar Run.
-- Al final sale un mensaje en ROJO a propósito con el resumen;
-- al ser un error, deshace todos los datos de prueba.
-- =========================================================
-- PRUEBAS DE LOS INDICADORES NORMALIZADOS (migraciones 061 y 062, D64)
-- Ejecutar con:  npx supabase test db
--
-- Martes 20/10/2026, contadores cada 15 minutos:
--   red 20 kWh (1.920 al día) · gas de la caldera 3 kWh (288) · refrigeración 2 kWh (192, submedidor eléctrico)
--   agua 0,01 m³ (0,96 m³; 40 l/h de mínimo nocturno) · exterior a 10 °C todo el día (8 grados-día de calefacción)
--   superficie climatizada 1.000 m²
-- =========================================================
begin;
set search_path = public, extensions;

create temp table resultados (n serial, t text);
grant all on resultados to public;
grant all on sequence resultados_n_seq to public;
select plan(34);

insert into proveedores (id, codigo, nombre) values
  ('f2000000-0000-0000-0000-00000000000a', 'IKA', 'Partner indicadores A'),
  ('f2000000-0000-0000-0000-00000000000b', 'IKB', 'Partner indicadores B');
insert into clientes (id, codigo, nombre) values ('f2100000-0000-0000-0000-000000000001', 'IKC', 'Cliente indicadores');
insert into proveedores_clientes (id_proveedor, id_cliente) values
  ('f2000000-0000-0000-0000-00000000000a', 'f2100000-0000-0000-0000-000000000001');
insert into edificios (id, id_cliente, codigo, nombre, zona_horaria) values
  ('f2200000-0000-0000-0000-000000000001', 'f2100000-0000-0000-0000-000000000001', 'IKE', 'Edificio indicadores', 'Europe/Madrid'),
  ('f2200000-0000-0000-0000-000000000002', 'f2100000-0000-0000-0000-000000000001', 'IKO', 'Otro edificio', 'Europe/Madrid');
insert into proveedores_edificios (id_proveedor, id_edificio) values
  ('f2000000-0000-0000-0000-00000000000a', 'f2200000-0000-0000-0000-000000000001');
insert into plantas (id, id_edificio, codigo, nombre, nivel) values
  ('f2300000-0000-0000-0000-00000000000e', 'f2200000-0000-0000-0000-000000000001', 'S1', 'Sótano', -1),
  ('f2300000-0000-0000-0000-000000000000', 'f2200000-0000-0000-0000-000000000001', 'P0', 'Planta baja', 0),
  ('f2300000-0000-0000-0000-000000000009', 'f2200000-0000-0000-0000-000000000002', 'P0', 'Planta baja', 0);
insert into recintos (id, id_planta, codigo, nombre, superficie_m2) values
  ('f2400000-0000-0000-0000-00000000000e', 'f2300000-0000-0000-0000-00000000000e', 'ALM', 'Almacén', 200),
  ('f2400000-0000-0000-0000-000000000000', 'f2300000-0000-0000-0000-000000000000', 'OF', 'Oficina', 500),
  ('f2400000-0000-0000-0000-000000000001', 'f2300000-0000-0000-0000-000000000000', 'SC', 'Sala de calderas', 30),
  ('f2400000-0000-0000-0000-000000000009', 'f2300000-0000-0000-0000-000000000009', 'X', 'Otro', 50);
insert into conexiones (id, id_edificio, id_tipo_conexion, codigo, nombre)
select x.id::uuid, x.ed::uuid, t.id, 'HTTP', 'Pasarela'
from (values ('f2500000-0000-0000-0000-000000000001', 'f2200000-0000-0000-0000-000000000001'),
             ('f2500000-0000-0000-0000-000000000009', 'f2200000-0000-0000-0000-000000000002')) x(id, ed)
cross join tipos_conexion t where t.codigo = 'ENVIO_HTTP';

create function pg_temp.sensor(p_id text, p_cod text, p_rec text, p_fam text, p_nat text, p_uni text, p_ene text,
                               p_funcion text, p_uso text) returns void language sql as $$
  insert into sensores (id, id_conexion, id_recinto, id_familia, id_naturaleza, id_tratamiento, id_tipo_energia,
                        codigo, nombre, unidad, direccion, funcion_medidor, id_uso_energia, fecha_alta)
  select p_id::uuid, case when p_rec like '%9' then 'f2500000-0000-0000-0000-000000000009' else 'f2500000-0000-0000-0000-000000000001' end::uuid,
         p_rec::uuid, f.id, n.id, t.id, te.id, p_cod, p_cod, p_uni,
         jsonb_build_object('clave', p_cod), p_funcion, (select id from usos_energia where codigo = p_uso), date '2026-10-01'
  from familias_sensor f, naturalezas_sensor n, tratamientos_sensor t, tipos_energia te
  where f.codigo = p_fam and n.codigo = p_nat and t.codigo = case p_nat when 'ACUMULATIVA' then 'DELTA' else 'PROMEDIO' end
    and te.codigo = p_ene;
$$;
select pg_temp.sensor('f2600000-0000-0000-0000-000000000001', 'GEN', 'f2400000-0000-0000-0000-000000000001', 'ENERGIA', 'ACUMULATIVA', 'kWh', 'ELECTRICIDAD', 'GENERAL', null);
select pg_temp.sensor('f2600000-0000-0000-0000-000000000002', 'GASC', 'f2400000-0000-0000-0000-000000000001', 'ENERGIA', 'ACUMULATIVA', 'kWh', 'GAS', 'USO', 'HVAC_CALEFACCION_ACS');
select pg_temp.sensor('f2600000-0000-0000-0000-000000000003', 'REF', 'f2400000-0000-0000-0000-000000000001', 'ENERGIA', 'ACUMULATIVA', 'kWh', 'ELECTRICIDAD', 'USO', 'HVAC_REFRIGERACION');
select pg_temp.sensor('f2600000-0000-0000-0000-000000000004', 'AGUA', 'f2400000-0000-0000-0000-000000000001', 'OTRA', 'ACUMULATIVA', 'm³', 'AGUA', null, null);
select pg_temp.sensor('f2600000-0000-0000-0000-000000000005', 'T-OF', 'f2400000-0000-0000-0000-000000000000', 'TEMPERATURA', 'INSTANTANEA', '°C', 'OTRA', null, null);
select pg_temp.sensor('f2600000-0000-0000-0000-000000000006', 'T-ALM', 'f2400000-0000-0000-0000-00000000000e', 'TEMPERATURA', 'INSTANTANEA', '°C', 'OTRA', null, null);
select pg_temp.sensor('f2600000-0000-0000-0000-000000000009', 'EXT', 'f2400000-0000-0000-0000-000000000009', 'ENERGIA', 'ACUMULATIVA', 'kWh', 'ELECTRICIDAD', 'USO', 'HVAC_REFRIGERACION');

insert into magnitudes_edificio (id, id_edificio, id_magnitud, ambito)
select x.id::uuid, 'f2200000-0000-0000-0000-000000000001', m.id, 'EDIFICIO'
from (values ('f2700000-0000-0000-0000-000000000001', 'CONSUMO_ELECTRICIDAD'), ('f2700000-0000-0000-0000-000000000002', 'CONSUMO_GAS'),
             ('f2700000-0000-0000-0000-000000000003', 'CONSUMO_AGUA')) x(id, cod)
join magnitudes m on m.codigo = x.cod;
insert into magnitudes_fuentes (id_magnitud_edificio, id_sensor) values
  ('f2700000-0000-0000-0000-000000000001', 'f2600000-0000-0000-0000-000000000001'),
  ('f2700000-0000-0000-0000-000000000002', 'f2600000-0000-0000-0000-000000000002'),
  ('f2700000-0000-0000-0000-000000000003', 'f2600000-0000-0000-0000-000000000004');

-- Contadores cada 15 minutos; la temperatura de la oficina, solo 12 horas (disponibilidad del 50 %)
insert into lecturas (id_sensor, fecha_hora, valor)
select x.id::uuid, t, 1000 + x.inc * (row_number() over (partition by x.id order by t) - 1)
from (values ('f2600000-0000-0000-0000-000000000001', 20.0), ('f2600000-0000-0000-0000-000000000002', 3.0),
             ('f2600000-0000-0000-0000-000000000003', 2.0), ('f2600000-0000-0000-0000-000000000004', 0.01)) x(id, inc)
cross join generate_series(timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-21 00:00 Europe/Madrid', interval '15 minutes') t;
insert into lecturas (id_sensor, fecha_hora, valor)
select 'f2600000-0000-0000-0000-000000000005', t, 21
from generate_series(timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-20 11:00 Europe/Madrid', interval '1 hour') t;
-- Exterior: observaciones horarias del servicio meteorológico
insert into clima_observaciones (id_edificio, fecha_hora, temperatura)
select 'f2200000-0000-0000-0000-000000000001', t, 10
from generate_series(timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-20 23:00 Europe/Madrid', interval '1 hour') t;

do $$ begin
  perform motor_calcular('f2200000-0000-0000-0000-000000000001',
                         timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-21 00:00 Europe/Madrid');
end $$;

-- Usuarios: técnico del Partner A y técnico del Partner B
insert into auth.users (id, email) values
  ('e9f20000-0000-0000-0000-000000000001', 'a@indicadores.test'), ('e9f20000-0000-0000-0000-000000000003', 'b@indicadores.test');
insert into usuarios (id, auth_user_id, nombre, email, id_rol)
select x.id::uuid, x.auth::uuid, x.nom, x.mail, r.id
from (values ('f2900000-0000-0000-0000-000000000001', 'e9f20000-0000-0000-0000-000000000001', 'Técnica A', 'a@indicadores.test'),
             ('f2900000-0000-0000-0000-000000000003', 'e9f20000-0000-0000-0000-000000000003', 'Técnico B', 'b@indicadores.test')) x(id, auth, nom, mail)
join roles r on r.codigo = 'TECNICO_PARTNER';
insert into usuarios_partners (id_usuario, id_proveedor) values
  ('f2900000-0000-0000-0000-000000000001', 'f2000000-0000-0000-0000-00000000000a'),
  ('f2900000-0000-0000-0000-000000000003', 'f2000000-0000-0000-0000-00000000000b');
create function pg_temp.login(p_auth uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_auth, 'role', 'authenticated', 'aal', 'aal2',
                    'session_id', gen_random_uuid())::text, true);
$$;
create function pg_temp.dia(p_ind text) returns numeric language sql as $$
  select round(valor::numeric, 3) from serie_indicador('f2200000-0000-0000-0000-000000000001', p_ind,
    timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-21 00:00 Europe/Madrid', 'dia');
$$;
create function pg_temp.disponible(p_ind text) returns boolean language sql as $$
  select (x->>'disponible')::boolean from jsonb_array_elements(indicadores_edificio('f2200000-0000-0000-0000-000000000001')) x
  where x->>'id' = p_ind;
$$;

-- Cola de indicadores diarios (062): lo que haría pg_cron con indicadores_ejecutar()
create function pg_temp.procesar() returns integer language plpgsql as $$
declare n integer := 0;
begin
  while public.indicadores_procesar_siguiente() is not null loop n := n + 1; end loop;
  return n;
end $$;

-- 0. El motor encola los días que recalcula; el cálculo los guarda por día
insert into resultados (t) select ok(exists (select 1 from indicadores_pendientes where id_edificio = 'f2200000-0000-0000-0000-000000000001' and fecha = '2026-10-20'),
  'El motor deja el día en la cola de indicadores');
do $$ begin perform pg_temp.procesar(); end $$;
insert into resultados (t) select ok(not exists (select 1 from indicadores_pendientes) and
          exists (select 1 from indicadores_diarios where fecha = '2026-10-20' and indicador = 'ENERGIA_FINAL_M2'),
  'Se calcula y se guarda por día');

-- 1. Sin superficie climatizada: los indicadores por m² no se calculan y la parametrización lo pide
select pg_temp.login('e9f20000-0000-0000-0000-000000000001');
set local role authenticated;
insert into resultados (t) select is(pg_temp.disponible('ENERGIA_FINAL_M2'), false, 'Sin superficie climatizada no hay energía por m²');
insert into resultados (t) select is(pg_temp.disponible('RER'), true, 'El RER no depende de la superficie');
insert into resultados (t) select ok((select (c->>'bloqueante')::boolean and not (c->>'ok')::boolean
           from jsonb_array_elements(estado_parametrizacion_edificio('f2200000-0000-0000-0000-000000000001')->'comprobaciones') c
           where c->>'codigo' = 'SUPERFICIE_CLIMATIZADA'), 'La parametrización exige la superficie climatizada');
insert into resultados (t) select is((configuracion_indicadores('f2200000-0000-0000-0000-000000000001')->'propuesta'->>'m2')::numeric, 500::numeric,
  'Propuesta: los recintos con sensor de temperatura, sin sótanos');
insert into resultados (t) select throws_like($$ select fijar_superficie_climatizada('f2200000-0000-0000-0000-000000000001', 0) $$, '%mayor que 0%',
  'La superficie climatizada debe ser positiva');
insert into resultados (t) select lives_ok($$ select fijar_superficie_climatizada('f2200000-0000-0000-0000-000000000001', 1000) $$, 'El Partner A la configura');

-- 2. Energía, carbono y renovables (UNE-EN ISO 52000-1)
insert into resultados (t) select is(pg_temp.dia('ENERGIA_FINAL_M2'), 2.208, 'Energía final: (1.920 + 288) / 1.000 m²');
insert into resultados (t) select is(pg_temp.dia('PRIMARIA_TOTAL_M2'), 4.891, 'Primaria total: 1.920 × 2,368 + 288 × 1,195');
insert into resultados (t) select is(pg_temp.dia('PRIMARIA_NREN_M2'), 4.094, 'Primaria no renovable: 1.920 × 1,954 + 288 × 1,190');
insert into resultados (t) select is(pg_temp.dia('CARBONO_M2'), 0.404, 'Huella de carbono: 1.920 × 0,183 + 288 × 0,182');
insert into resultados (t) select is(pg_temp.dia('RER'), 16.282, 'RER: (primaria total − no renovable) / total');
insert into resultados (t) select is(pg_temp.dia('USO_PCT:HVAC'), 21.739, 'Climatización: (288 + 192) / 2.208');
insert into resultados (t) select is((select count(*)::integer from serie_indicador('f2200000-0000-0000-0000-000000000001', 'ENERGIA_FINAL_M2',
            timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-21 00:00 Europe/Madrid', '15min')), 96,
  'Los indicadores de energía también cada 15 minutos');

-- 3. Agua (UNE-EN ISO 46001) y datos (UNE-EN 17267)
insert into resultados (t) select is(pg_temp.dia('AGUA_M2'), 0.001, 'Intensidad hídrica: 0,96 m³ / 1.000 m²');
insert into resultados (t) select is(pg_temp.dia('CAUDAL_NOCTURNO'), 40.000, 'Caudal mínimo nocturno: 0,01 m³ cada 15 min = 40 l/h');
insert into resultados (t) select throws_like($$ select * from serie_indicador('f2200000-0000-0000-0000-000000000001', 'CAUDAL_NOCTURNO',
                     timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-21 00:00 Europe/Madrid', 'hora') $$,
  '%se calcula por días%', 'Los indicadores diarios no admiten horas');
insert into resultados (t) select is(pg_temp.dia('DATOS_DISPONIBILIDAD'), 75.000, 'Disponibilidad: 4 contadores completos, la oficina al 50 % y el almacén sin datos (4,5 de 6)');
insert into resultados (t) select is(pg_temp.dia('DATOS_CALIDAD'), 100.000, 'Calidad: todas las lecturas válidas');

-- 4. Máquinas de climatización
insert into resultados (t) select is(pg_temp.disponible('CALOR_UTIL'), false, 'Sin máquinas no hay calor útil');
insert into resultados (t) select throws_like($$ select guardar_maquina_climatizacion('f2200000-0000-0000-0000-000000000001',
                     '{"nombre": "Caldera", "tecnologia": "CALDERA", "servicio": "CALEFACCION", "rendimiento_pct": "95", "id_sensor": "f2600000-0000-0000-0000-000000000003"}') $$,
  '%debe medir gas%', 'El submedidor de una caldera mide gas');
insert into resultados (t) select throws_like($$ select guardar_maquina_climatizacion('f2200000-0000-0000-0000-000000000001',
                     '{"nombre": "Ajena", "tecnologia": "ENFRIADORA", "servicio": "REFRIGERACION", "seer": "4", "id_sensor": "f2600000-0000-0000-0000-000000000009"}') $$,
  '%no es de este edificio%', 'El submedidor es del mismo edificio');
insert into resultados (t) select lives_ok($$ select guardar_maquina_climatizacion('f2200000-0000-0000-0000-000000000001',
                     '{"nombre": "Caldera", "tecnologia": "CALDERA", "servicio": "CALEFACCION", "rendimiento_pct": "95", "id_sensor": "f2600000-0000-0000-0000-000000000002"}');
                   select guardar_maquina_climatizacion('f2200000-0000-0000-0000-000000000001',
                     '{"nombre": "Enfriadora", "tecnologia": "ENFRIADORA", "servicio": "REFRIGERACION", "seer": "4,0", "eer": "2,9", "id_sensor": "f2600000-0000-0000-0000-000000000003"}');
                   select guardar_maquina_climatizacion('f2200000-0000-0000-0000-000000000001',
                     '{"nombre": "Bomba de calor sin submedidor", "tecnologia": "BOMBA_CALOR", "servicio": "REVERSIBLE", "scop": "3,8"}') $$,
  'El Partner A da de alta las máquinas');
insert into resultados (t) select throws_like($$ select guardar_maquina_climatizacion('f2200000-0000-0000-0000-000000000001',
                     '{"nombre": "Otra", "tecnologia": "ENFRIADORA", "servicio": "REFRIGERACION", "seer": "4", "id_sensor": "f2600000-0000-0000-0000-000000000003"}') $$,
  '%ya está asignado%', 'Un submedidor, una máquina');
insert into resultados (t) select ok((select c->>'detalle' like '%Bomba de calor sin submedidor»: sin submedidor, falta el SEER o el EER%' and not (c->>'bloqueante')::boolean
           from jsonb_array_elements(estado_parametrizacion_edificio('f2200000-0000-0000-0000-000000000001')->'comprobaciones') c
           where c->>'codigo' = 'MAQUINAS_CLIMATIZACION'), 'La máquina sin submedidor se avisa, sin bloquear');
-- Las máquinas encolan sus dos últimos años
reset role;
do $$ begin perform pg_temp.procesar(); end $$;
select pg_temp.login('e9f20000-0000-0000-0000-000000000001');
set local role authenticated;
insert into resultados (t) select is(pg_temp.dia('CALOR_UTIL'), 273.600, 'Calor útil: 288 kWh de gas × 95 %');
insert into resultados (t) select is(pg_temp.dia('FRIO_UTIL'), 768.000, 'Frío útil: 192 kWh × SEER 4 (preferente sobre el EER)');
insert into resultados (t) select is(pg_temp.dia('CALEFACCION_GD'), 36.000, 'Calefacción: 288 kWh / 8 grados-día / 1.000 m² = 36 Wh');
insert into resultados (t) select is((select (x->>'valor')::numeric(10,3) from jsonb_array_elements(indicadores_anuales('f2200000-0000-0000-0000-000000000001')->'indicadores') x
           where x->>'id' = 'ENERGIA_FINAL_M2'), 2.208::numeric(10,3), 'Año móvil: suma de los días');
reset role;

-- 5. Partner B: nada del edificio del Partner A
select pg_temp.login('e9f20000-0000-0000-0000-000000000003');
set local role authenticated;
insert into resultados (t) select is((select count(*)::integer from maquinas_climatizacion), 0, 'El Partner B NO ve las máquinas del Partner A');
insert into resultados (t) select is((select count(*)::integer from indicadores_diarios), 0, 'Ni sus indicadores diarios');
insert into resultados (t) select throws_like($$ select * from serie_indicador('f2200000-0000-0000-0000-000000000001', 'RER',
                     timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-21 00:00 Europe/Madrid', 'dia') $$,
  '%sin acceso%', 'Ni sus series de indicadores');
reset role;

-- 6. Sustituir el submedidor: la máquina pasa al sensor nuevo
insert into sensores (id, id_conexion, id_recinto, id_familia, id_naturaleza, id_tratamiento, id_tipo_energia, codigo, nombre, unidad,
                      funcion_medidor, id_uso_energia, id_sensor_anterior)
select 'f2600000-0000-0000-0000-000000000013', id_conexion, id_recinto, id_familia, id_naturaleza, id_tratamiento, id_tipo_energia,
       'REF2', 'REF2', unidad, funcion_medidor, id_uso_energia, id
from sensores where id = 'f2600000-0000-0000-0000-000000000003';
insert into resultados (t) select is((select id_sensor from maquinas_climatizacion where nombre = 'Enfriadora'), 'f2600000-0000-0000-0000-000000000013'::uuid,
  'Al sustituir el submedidor, la máquina pasa al sensor nuevo');

do $$
declare v_total int; v_fallos int; v_detalle text;
begin
  select count(*), count(*) filter (where t like 'not ok%'),
         string_agg(split_part(t, E'
', 1), E'
' order by n) filter (where t like 'not ok%')
    into v_total, v_fallos, v_detalle from resultados;
  if v_fallos = 0 and v_total = 34 then
    raise exception 'RESULTADO: % de 34 pruebas OK. Todo correcto (los datos de prueba se han deshecho).', v_total;
  else
    raise exception E'RESULTADO: % pruebas ejecutadas, % FALLAN:
%', v_total, v_fallos, coalesce(v_detalle, '(faltan pruebas)');
  end if;
end;
$$;
