-- VERSIÓN PARA EL SQL EDITOR DE SUPABASE: pegar entero y pulsar Run.
-- Al final sale un mensaje en ROJO a propósito con el resumen;
-- al ser un error, deshace todos los datos de prueba.
-- =========================================================
-- PRUEBAS DE LA PANTALLA DE CLIENTE (migración 063, D65)
-- Ejecutar con:  npx supabase test db
--
-- Cliente del Partner A con dos edificios (martes 20/10/2026, contadores cada 15 minutos):
--   A1: red 20 kWh (1.920 al día), 1.000 m² climatizados, operativo
--   A2: red 5 kWh (480 al día), 500 m² climatizados, un sensor sin comunicación
-- Conjunto: (1.920 + 480) / 1.500 m² = 1,6 kWh/m² (no la media de 1,92 y 0,96)
-- Cliente del Partner B con su propio edificio.
-- =========================================================
begin;
set search_path = public, extensions;

create temp table resultados (n serial, t text);
grant all on resultados to public;
grant all on sequence resultados_n_seq to public;
select plan(14);

insert into proveedores (id, codigo, nombre) values
  ('f3000000-0000-0000-0000-00000000000a', 'PCA', 'Partner cliente A'),
  ('f3000000-0000-0000-0000-00000000000b', 'PCB', 'Partner cliente B');
insert into clientes (id, codigo, nombre, cif) values
  ('f3100000-0000-0000-0000-00000000000a', 'PCCA', 'Grupo sanitario A', 'B00000000'),
  ('f3100000-0000-0000-0000-00000000000b', 'PCCB', 'Cliente B', null);
insert into proveedores_clientes (id_proveedor, id_cliente) values
  ('f3000000-0000-0000-0000-00000000000a', 'f3100000-0000-0000-0000-00000000000a'),
  ('f3000000-0000-0000-0000-00000000000b', 'f3100000-0000-0000-0000-00000000000b');
insert into edificios (id, id_cliente, codigo, nombre, zona_horaria, municipio, latitud, longitud, uso_edificio, superficie_climatizada_m2, estado) values
  ('f3200000-0000-0000-0000-000000000001', 'f3100000-0000-0000-0000-00000000000a', 'PCA1', 'Residencia', 'Europe/Madrid', 'Madrid', 40.43, -3.68, 'Residencial sanitario', 1000, 'OPERATIVO'),
  ('f3200000-0000-0000-0000-000000000002', 'f3100000-0000-0000-0000-00000000000a', 'PCA2', 'Centro de salud', 'Europe/Madrid', 'Zaragoza', 41.65, -0.89, 'Sanitario', 500, 'OPERATIVO'),
  ('f3200000-0000-0000-0000-000000000009', 'f3100000-0000-0000-0000-00000000000b', 'PCB1', 'Edificio de B', 'Europe/Madrid', 'Sevilla', 37.39, -5.98, 'Oficinas', 800, 'OPERATIVO');
insert into proveedores_edificios (id_proveedor, id_edificio) values
  ('f3000000-0000-0000-0000-00000000000a', 'f3200000-0000-0000-0000-000000000001'),
  ('f3000000-0000-0000-0000-00000000000a', 'f3200000-0000-0000-0000-000000000002'),
  ('f3000000-0000-0000-0000-00000000000b', 'f3200000-0000-0000-0000-000000000009');
insert into plantas (id, id_edificio, codigo, nombre, nivel) values
  ('f3300000-0000-0000-0000-000000000001', 'f3200000-0000-0000-0000-000000000001', 'P0', 'Planta baja', 0),
  ('f3300000-0000-0000-0000-000000000002', 'f3200000-0000-0000-0000-000000000002', 'P0', 'Planta baja', 0),
  ('f3300000-0000-0000-0000-000000000009', 'f3200000-0000-0000-0000-000000000009', 'P0', 'Planta baja', 0);
insert into recintos (id, id_planta, codigo, nombre) values
  ('f3400000-0000-0000-0000-000000000001', 'f3300000-0000-0000-0000-000000000001', 'CC', 'Cuarto de contadores'),
  ('f3400000-0000-0000-0000-000000000002', 'f3300000-0000-0000-0000-000000000002', 'CC', 'Cuarto de contadores'),
  ('f3400000-0000-0000-0000-000000000009', 'f3300000-0000-0000-0000-000000000009', 'CC', 'Cuarto de contadores');
insert into conexiones (id, id_edificio, id_tipo_conexion, codigo, nombre)
select ('f3500000-0000-0000-0000-00000000000' || x.n)::uuid, ('f3200000-0000-0000-0000-00000000000' || x.n)::uuid, t.id, 'HTTP', 'Pasarela'
from (values ('1'), ('2'), ('9')) x(n) cross join tipos_conexion t where t.codigo = 'ENVIO_HTTP';
insert into sensores (id, id_conexion, id_recinto, id_familia, id_naturaleza, id_tratamiento, id_tipo_energia,
                      codigo, nombre, unidad, direccion, funcion_medidor, fecha_alta)
select ('f3600000-0000-0000-0000-00000000000' || x.n)::uuid, ('f3500000-0000-0000-0000-00000000000' || x.n)::uuid,
       ('f3400000-0000-0000-0000-00000000000' || x.n)::uuid, f.id, n.id, t.id, te.id, 'GEN', 'Contador general', 'kWh',
       '{"clave": "GEN"}', 'GENERAL', date '2026-10-01'
from (values ('1'), ('2'), ('9')) x(n), familias_sensor f, naturalezas_sensor n, tratamientos_sensor t, tipos_energia te
where f.codigo = 'ENERGIA' and n.codigo = 'ACUMULATIVA' and t.codigo = 'DELTA' and te.codigo = 'ELECTRICIDAD';
insert into magnitudes_edificio (id, id_edificio, id_magnitud, ambito)
select ('f3700000-0000-0000-0000-00000000000' || x.n)::uuid, ('f3200000-0000-0000-0000-00000000000' || x.n)::uuid, m.id, 'EDIFICIO'
from (values ('1'), ('2'), ('9')) x(n) join magnitudes m on m.codigo = 'CONSUMO_ELECTRICIDAD';
insert into magnitudes_fuentes (id_magnitud_edificio, id_sensor)
select ('f3700000-0000-0000-0000-00000000000' || x.n)::uuid, ('f3600000-0000-0000-0000-00000000000' || x.n)::uuid
from (values ('1'), ('2'), ('9')) x(n);
insert into lecturas (id_sensor, fecha_hora, valor)
select ('f3600000-0000-0000-0000-00000000000' || x.n)::uuid, t, 1000 + x.inc * (row_number() over (partition by x.n order by t) - 1)
from (values ('1', 20.0), ('2', 5.0), ('9', 10.0)) x(n, inc)
cross join generate_series(timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-21 00:00 Europe/Madrid', interval '15 minutes') t;
do $$
declare e uuid;
begin
  foreach e in array array['f3200000-0000-0000-0000-000000000001', 'f3200000-0000-0000-0000-000000000002',
                           'f3200000-0000-0000-0000-000000000009']::uuid[] loop
    perform motor_calcular(e, timestamptz '2026-10-20 00:00 Europe/Madrid', timestamptz '2026-10-21 00:00 Europe/Madrid');
  end loop;
  while public.indicadores_procesar_siguiente() is not null loop end loop;
end $$;
-- A2: un sensor sin comunicación
insert into incidencias_comunicacion (id_sensor) values ('f3600000-0000-0000-0000-000000000002');
insert into averias_simuladas (id_edificio, tipo, fin)
select id, 'COS_PHI_BAJO', now() + interval '10 minutes' from edificios where codigo = 'PCA1';
update edificios set codigo = 'DEMO-RESIDENCIA' where codigo = 'PCA1';

-- Usuarios: técnico del Partner A y técnico del Partner B
insert into auth.users (id, email) values
  ('e9f30000-0000-0000-0000-000000000001', 'a@cliente.test'), ('e9f30000-0000-0000-0000-000000000003', 'b@cliente.test');
insert into usuarios (id, auth_user_id, nombre, email, id_rol)
select x.id::uuid, x.auth::uuid, x.nom, x.mail, r.id
from (values ('f3900000-0000-0000-0000-000000000001', 'e9f30000-0000-0000-0000-000000000001', 'Técnica A', 'a@cliente.test'),
             ('f3900000-0000-0000-0000-000000000003', 'e9f30000-0000-0000-0000-000000000003', 'Técnico B', 'b@cliente.test')) x(id, auth, nom, mail)
join roles r on r.codigo = 'TECNICO_PARTNER';
insert into usuarios_partners (id_usuario, id_proveedor) values
  ('f3900000-0000-0000-0000-000000000001', 'f3000000-0000-0000-0000-00000000000a'),
  ('f3900000-0000-0000-0000-000000000003', 'f3000000-0000-0000-0000-00000000000b');
create function pg_temp.login(p_auth uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_auth, 'role', 'authenticated', 'aal', 'aal2',
                    'session_id', gen_random_uuid())::text, true);
$$;
create function pg_temp.ind(p_id text) returns jsonb language sql as $$
  select x from jsonb_array_elements(indicadores_ambito('CLIENTE', 'f3100000-0000-0000-0000-00000000000a')->'indicadores') x
  where x->>'id' = p_id;
$$;

-- 1. Partner A: mapa, ranking, conjunto, alarmas y ficha de su cliente
select pg_temp.login('e9f30000-0000-0000-0000-000000000001');
set local role authenticated;
insert into resultados (t) select is(jsonb_array_length(edificios_mapa('CLIENTE', 'f3100000-0000-0000-0000-00000000000a')), 2, 'El mapa tiene los dos edificios del cliente');
insert into resultados (t) select is((select x->>'estado_mapa' from jsonb_array_elements(edificios_mapa('CLIENTE', 'f3100000-0000-0000-0000-00000000000a')) x
           where x->>'nombre' = 'Centro de salud'), 'COMUNICACION', 'Un sensor sin comunicación: naranja en el mapa');
insert into resultados (t) select is((select x->>'estado_mapa' from jsonb_array_elements(edificios_mapa('CLIENTE', 'f3100000-0000-0000-0000-00000000000a')) x
           where x->>'nombre' = 'Residencia'), 'OK', 'Sin incidencias: verde');
insert into resultados (t) select is((select round((x->>'kwh_m2')::numeric, 2) from jsonb_array_elements(edificios_mapa('CLIENTE', 'f3100000-0000-0000-0000-00000000000a')) x
           where x->>'nombre' = 'Residencia'), 1.92, 'Energía final por m² del año móvil en el mapa');
insert into resultados (t) select is(round((pg_temp.ind('ENERGIA_FINAL_M2')->>'valor')::numeric, 3), 1.600, 'Conjunto: suma de consumos entre suma de superficies (2.400 / 1.500)');
insert into resultados (t) select is((select array_agg(e->>'nombre') from jsonb_array_elements(pg_temp.ind('ENERGIA_FINAL_M2')->'edificios') e),
  array['Residencia', 'Centro de salud'], 'Ranking: de más a menos kWh/m²');
insert into resultados (t) select is((select round((e->>'valor')::numeric, 2) from jsonb_array_elements(pg_temp.ind('ENERGIA_FINAL_M2')->'edificios') e
           where e->>'nombre' = 'Centro de salud'), 0.96, 'Y el valor de cada edificio');
insert into resultados (t) select is(pg_temp.ind('ENERGIA_FINAL_M2')->'variacion', 'null'::jsonb, 'Sin año anterior no hay variación');
insert into resultados (t) select is((select count(*)::integer from jsonb_array_elements(alarmas_ambito('CLIENTE', 'f3100000-0000-0000-0000-00000000000a')) a
           where a->>'edificio' = 'Centro de salud' and a->>'tipo' = 'COMUNICACION'), 1, 'Alarmas del cliente, con su edificio');
insert into resultados (t) select is(ficha_cliente('f3100000-0000-0000-0000-00000000000a')->>'partner', 'Partner cliente A', 'Ficha del cliente con su Partner');
insert into resultados (t) select is((ficha_cliente('f3100000-0000-0000-0000-00000000000a')->>'superficie_climatizada')::numeric, 1500::numeric, 'Y la superficie de sus edificios');
reset role;

-- 2. Partner B: nada del cliente del Partner A
select pg_temp.login('e9f30000-0000-0000-0000-000000000003');
set local role authenticated;
insert into resultados (t) select is(jsonb_array_length(edificios_mapa('CLIENTE', 'f3100000-0000-0000-0000-00000000000a')), 0, 'El Partner B NO ve los edificios del cliente A');
insert into resultados (t) select is(jsonb_array_length(indicadores_ambito('CLIENTE', 'f3100000-0000-0000-0000-00000000000a')->'indicadores'), 0, 'Ni sus indicadores');
reset role;

-- 3. Averías simuladas con su edificio (el simulador las aplica solo ahí)
insert into resultados (t) select is((select edificio from averias_simuladas_activas() limit 1), 'DEMO-RESIDENCIA', 'Cada avería simulada lleva su edificio');

do $$
declare v_total int; v_fallos int; v_detalle text;
begin
  select count(*), count(*) filter (where t like 'not ok%'),
         string_agg(split_part(t, E'
', 1), E'
' order by n) filter (where t like 'not ok%')
    into v_total, v_fallos, v_detalle from resultados;
  if v_fallos = 0 and v_total = 14 then
    raise exception 'RESULTADO: % de 14 pruebas OK. Todo correcto (los datos de prueba se han deshecho).', v_total;
  else
    raise exception E'RESULTADO: % pruebas ejecutadas, % FALLAN:
%', v_total, v_fallos, coalesce(v_detalle, '(faltan pruebas)');
  end if;
end;
$$;
