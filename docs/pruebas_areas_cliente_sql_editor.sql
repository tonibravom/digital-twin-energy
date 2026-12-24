-- VERSIÓN PARA EL SQL EDITOR DE SUPABASE: pegar entero y pulsar Run.
-- Al final sale un mensaje en ROJO a propósito con el resumen;
-- al ser un error, deshace todos los datos de prueba.
-- =========================================================
-- PRUEBAS DE LAS ÁREAS DEL CLIENTE (migración 068, D71)
--
-- Ayuntamiento (Partner A) con dos áreas: Educación (dos colegios) y Deportes (un polideportivo), y un
-- edificio sin área (el ayuntamiento). Usuarios: la gerente (todo el cliente), el jefe de Educación
-- (alcance por áreas), la directora de un colegio (edificios concretos) y un técnico del Partner B.
-- =========================================================
begin;
set search_path = public, extensions;

create temp table resultados (n serial, t text);
grant all on resultados to public;
grant all on sequence resultados_n_seq to public;
select plan(38);

insert into proveedores (id, codigo, nombre) values
  ('f7000000-0000-0000-0000-00000000000a', 'ARA', 'Partner áreas A'),
  ('f7000000-0000-0000-0000-00000000000b', 'ARB', 'Partner áreas B');
insert into clientes (id, codigo, nombre) values
  ('f7100000-0000-0000-0000-000000000001', 'AYTO', 'Ayuntamiento'),
  ('f7100000-0000-0000-0000-000000000002', 'OTRO', 'Otro cliente');
insert into proveedores_clientes (id_proveedor, id_cliente) values
  ('f7000000-0000-0000-0000-00000000000a', 'f7100000-0000-0000-0000-000000000001'),
  ('f7000000-0000-0000-0000-00000000000b', 'f7100000-0000-0000-0000-000000000002');
insert into areas_cliente (id, id_cliente, codigo, nombre) values
  ('f7a00000-0000-0000-0000-000000000001', 'f7100000-0000-0000-0000-000000000001', 'EDU', 'Educación'),
  ('f7a00000-0000-0000-0000-000000000002', 'f7100000-0000-0000-0000-000000000001', 'DEP', 'Deportes'),
  ('f7a00000-0000-0000-0000-000000000009', 'f7100000-0000-0000-0000-000000000002', 'X', 'Área de otro cliente');
insert into edificios (id, id_cliente, id_area, codigo, nombre, zona_horaria) values
  ('f7200000-0000-0000-0000-000000000001', 'f7100000-0000-0000-0000-000000000001', 'f7a00000-0000-0000-0000-000000000001', 'COL1', 'Colegio Norte', 'Europe/Madrid'),
  ('f7200000-0000-0000-0000-000000000002', 'f7100000-0000-0000-0000-000000000001', 'f7a00000-0000-0000-0000-000000000001', 'COL2', 'Colegio Sur', 'Europe/Madrid'),
  ('f7200000-0000-0000-0000-000000000003', 'f7100000-0000-0000-0000-000000000001', 'f7a00000-0000-0000-0000-000000000002', 'POLI', 'Polideportivo', 'Europe/Madrid'),
  ('f7200000-0000-0000-0000-000000000004', 'f7100000-0000-0000-0000-000000000001', null, 'CASA', 'Casa consistorial', 'Europe/Madrid');
insert into proveedores_edificios (id_proveedor, id_edificio)
select 'f7000000-0000-0000-0000-00000000000a', id from edificios where id_cliente = 'f7100000-0000-0000-0000-000000000001';

-- Octubre de 2026: 100 kWh/día cada colegio, 50 el polideportivo y 30 la casa consistorial
insert into resumenes_diarios (id_edificio, fecha, indicador, valor, completo, origen)
select x.ed::uuid, d::date, 'CONSUMO_ELECTRICIDAD', x.v, true, 'MOTOR'
from generate_series('2026-10-01'::date, '2026-10-31'::date, interval '1 day') d,
     (values ('f7200000-0000-0000-0000-000000000001', 100.0), ('f7200000-0000-0000-0000-000000000002', 100.0),
             ('f7200000-0000-0000-0000-000000000003', 50.0), ('f7200000-0000-0000-0000-000000000004', 30.0)) x(ed, v);

insert into auth.users (id, email) values
  ('e9f70000-0000-0000-0000-000000000001', 'gerente@areas.test'), ('e9f70000-0000-0000-0000-000000000002', 'educacion@areas.test'),
  ('e9f70000-0000-0000-0000-000000000003', 'directora@areas.test'), ('e9f70000-0000-0000-0000-000000000004', 'tecb@areas.test'),
  ('e9f70000-0000-0000-0000-000000000005', 'teca@areas.test');
insert into usuarios (id, auth_user_id, nombre, email, id_rol)
select x.id::uuid, x.auth::uuid, x.nom, x.mail, r.id
from (values ('f7900000-0000-0000-0000-000000000001', 'e9f70000-0000-0000-0000-000000000001', 'Gerente', 'gerente@areas.test', 'USUARIO_CLIENTE'),
             ('f7900000-0000-0000-0000-000000000002', 'e9f70000-0000-0000-0000-000000000002', 'Jefe de Educación', 'educacion@areas.test', 'USUARIO_CLIENTE'),
             ('f7900000-0000-0000-0000-000000000003', 'e9f70000-0000-0000-0000-000000000003', 'Directora', 'directora@areas.test', 'USUARIO_CLIENTE'),
             ('f7900000-0000-0000-0000-000000000004', 'e9f70000-0000-0000-0000-000000000004', 'Técnico B', 'tecb@areas.test', 'TECNICO_PARTNER'),
             ('f7900000-0000-0000-0000-000000000005', 'e9f70000-0000-0000-0000-000000000005', 'Técnica A', 'teca@areas.test', 'ADMIN_PARTNER'))
     x(id, auth, nom, mail, rol)
join roles r on r.codigo = x.rol;
insert into usuarios_clientes (id_usuario, id_cliente, tipo_alcance) values
  ('f7900000-0000-0000-0000-000000000001', 'f7100000-0000-0000-0000-000000000001', 'MASTER'),
  ('f7900000-0000-0000-0000-000000000002', 'f7100000-0000-0000-0000-000000000001', 'AREAS'),
  ('f7900000-0000-0000-0000-000000000003', 'f7100000-0000-0000-0000-000000000001', 'RESTRINGIDO');
insert into usuarios_areas (id_usuario, id_area) values ('f7900000-0000-0000-0000-000000000002', 'f7a00000-0000-0000-0000-000000000001');
insert into usuarios_edificios (id_usuario, id_edificio) values ('f7900000-0000-0000-0000-000000000003', 'f7200000-0000-0000-0000-000000000001');
insert into usuarios_partners (id_usuario, id_proveedor) values
  ('f7900000-0000-0000-0000-000000000004', 'f7000000-0000-0000-0000-00000000000b'),
  ('f7900000-0000-0000-0000-000000000005', 'f7000000-0000-0000-0000-00000000000a');
create function pg_temp.login(p_auth uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_auth, 'role', 'authenticated', 'aal', 'aal2',
                    'session_id', gen_random_uuid())::text, true);
$$;
create function pg_temp.codigos() returns text language sql as $$
  select string_agg(codigo, ',' order by codigo) from edificios where id_cliente = 'f7100000-0000-0000-0000-000000000001';
$$;
create function pg_temp.energia(p_nivel text, p_id uuid) returns numeric language sql as $$
  select (i->>'valor')::numeric from jsonb_array_elements(kpis_ambito(p_nivel, p_id, date '2026-10-31')->'indicadores') i
  where i->>'codigo' = 'energia';
$$;

-- 1. Integridad
insert into resultados (t) select throws_ok($$ update edificios set id_area = 'f7a00000-0000-0000-0000-000000000009' where id = 'f7200000-0000-0000-0000-000000000004' $$,
  '23514', null, 'Un edificio no puede estar en un área de otro cliente');
insert into resultados (t) select throws_ok($$ insert into usuarios_areas (id_usuario, id_area) values ('f7900000-0000-0000-0000-000000000002', 'f7a00000-0000-0000-0000-000000000009') $$,
  '23514', null, 'Ni un usuario tener un área de un cliente que no es suyo');
insert into resultados (t) select throws_ok($$ insert into areas_cliente (id_cliente, codigo, nombre) values ('f7100000-0000-0000-0000-000000000001', 'edu', 'Otra') $$,
  '23505', null, 'El código del área no se repite en el cliente');

-- 2. Lo que ve cada uno
select pg_temp.login('e9f70000-0000-0000-0000-000000000001');
set local role authenticated;
insert into resultados (t) select is(pg_temp.codigos(), 'CASA,COL1,COL2,POLI', 'La gerente (todo el cliente) ve los 4 edificios');
insert into resultados (t) select is((areas_de_cliente('f7100000-0000-0000-0000-000000000001')->>'ve_todo')::boolean, true, 'Y ve todo el cliente');
insert into resultados (t) select is(jsonb_array_length(areas_de_cliente('f7100000-0000-0000-0000-000000000001')->'areas'), 2, 'Con sus dos áreas');
insert into resultados (t) select is((areas_de_cliente('f7100000-0000-0000-0000-000000000001')->>'sin_area')::int, 1, 'Y un edificio sin área');
insert into resultados (t) select is(pg_temp.energia('AREA', 'f7a00000-0000-0000-0000-000000000001'), 6200::numeric, 'KPIs de un área: los dos colegios (200 × 31)');
insert into resultados (t) select is(pg_temp.energia('SIN_AREA', 'f7100000-0000-0000-0000-000000000001'), 930::numeric, 'Los edificios sin área: 30 × 31');
insert into resultados (t) select is((select count(*) from kpis_lista('AREAS', 'f7100000-0000-0000-0000-000000000001', date '2026-10-31')), 3::bigint,
  'Comparar áreas: Educación, Deportes y «sin área»');
insert into resultados (t) select is((select energia_kwh from kpis_lista('AREAS', 'f7100000-0000-0000-0000-000000000001', date '2026-10-31')
           where id = 'f7a00000-0000-0000-0000-000000000002'), 1550::double precision, 'Deportes: 50 × 31');
reset role;

select pg_temp.login('e9f70000-0000-0000-0000-000000000002');
set local role authenticated;
insert into resultados (t) select is(pg_temp.codigos(), 'COL1,COL2', 'El jefe de Educación solo ve los colegios');
insert into resultados (t) select is((areas_de_cliente('f7100000-0000-0000-0000-000000000001')->>'ve_todo')::boolean, false, 'No ve todo el cliente');
insert into resultados (t) select is((areas_de_cliente('f7100000-0000-0000-0000-000000000001')->'areas'->0->>'nombre'), 'Educación', 'Solo su área…');
insert into resultados (t) select is((select count(*) from areas_cliente), 1::bigint, '… y no sabe que existe Deportes');
insert into resultados (t) select is(pg_temp.energia('CLIENTE', 'f7100000-0000-0000-0000-000000000001'), 6200::numeric,
  'Los KPIs del cliente, para él, son los de su área');
insert into resultados (t) select is((select count(*) from kpis_lista('AREA', 'f7a00000-0000-0000-0000-000000000002', date '2026-10-31')), 0::bigint,
  'Pedir los KPIs de Deportes no le da nada');
reset role;
-- Un colegio nuevo en su área: lo ve sin asignárselo
insert into edificios (id, id_cliente, id_area, codigo, nombre) values
  ('f7200000-0000-0000-0000-000000000005', 'f7100000-0000-0000-0000-000000000001', 'f7a00000-0000-0000-0000-000000000001', 'COL3', 'Colegio Este');
select pg_temp.login('e9f70000-0000-0000-0000-000000000002');
set local role authenticated;
insert into resultados (t) select is(pg_temp.codigos(), 'COL1,COL2,COL3', 'Un edificio nuevo en su área lo ve sin asignárselo');
reset role;

select pg_temp.login('e9f70000-0000-0000-0000-000000000003');
set local role authenticated;
insert into resultados (t) select is(pg_temp.codigos(), 'COL1', 'La directora (edificio concreto) solo ve su colegio');
insert into resultados (t) select is((select count(*) from areas_cliente), 1::bigint, 'Y el área de su colegio');
reset role;

select pg_temp.login('e9f70000-0000-0000-0000-000000000004');
set local role authenticated;
insert into resultados (t) select is(pg_temp.codigos(), null, 'El Partner B NO ve los edificios del ayuntamiento');
insert into resultados (t) select throws_ok($$ select guardar_area_cliente('f7100000-0000-0000-0000-000000000001', 'CUL', 'Cultura') $$,
  '42501', null, 'Ni puede crearle áreas');
reset role;

-- 3. Avisos y destinatarios: alcanzar un edificio
insert into resultados (t) select is(private.usuario_alcanza_edificio('f7900000-0000-0000-0000-000000000002', 'f7200000-0000-0000-0000-000000000002'), true,
  'El jefe de Educación puede recibir avisos de un colegio');
insert into resultados (t) select is(private.usuario_alcanza_edificio('f7900000-0000-0000-0000-000000000002', 'f7200000-0000-0000-0000-000000000003'), false,
  'Pero NO del polideportivo');

-- 4. Alta de usuarios por áreas (las reglas)
insert into resultados (t) select throws_ok($$ select private.comprobar_alta_usuario('f7900000-0000-0000-0000-000000000005', 'USUARIO_CLIENTE', null, 'AREAS',
                      array['f7100000-0000-0000-0000-000000000001']::uuid[], null, null) $$,
  null, 'Un usuario por áreas necesita al menos un área', 'Por áreas sin ningún área: no');
insert into resultados (t) select throws_ok($$ select private.comprobar_alta_usuario('f7900000-0000-0000-0000-000000000005', 'USUARIO_CLIENTE', null, 'AREAS',
                      array['f7100000-0000-0000-0000-000000000001']::uuid[], null, array['f7a00000-0000-0000-0000-000000000009']::uuid[]) $$,
  null, 'Algún área no existe, está dada de baja o no es de los clientes indicados', 'Ni con un área de otro cliente');
insert into resultados (t) select lives_ok($$ select private.comprobar_alta_usuario('f7900000-0000-0000-0000-000000000005', 'USUARIO_CLIENTE', null, 'AREAS',
                      array['f7100000-0000-0000-0000-000000000001']::uuid[], null, array['f7a00000-0000-0000-0000-000000000002']::uuid[]) $$,
  'El Partner A puede crear un usuario del área de Deportes');

-- 4b. Varias áreas a la vez (D72, migración 069)
select pg_temp.login('e9f70000-0000-0000-0000-000000000001');
set local role authenticated;
create temp table sel as select crear_seleccion_areas('f7100000-0000-0000-0000-000000000001',
  array['f7a00000-0000-0000-0000-000000000001', 'f7a00000-0000-0000-0000-000000000002']::uuid[]) as id;
grant select on sel to public;
insert into resultados (t) select is(pg_temp.energia('SELECCION', (select id from sel)), 7750::numeric, 'Educación + Deportes: (200 + 50) × 31');
insert into resultados (t) select is(crear_seleccion_areas('f7100000-0000-0000-0000-000000000001',
  array['f7a00000-0000-0000-0000-000000000002', 'f7a00000-0000-0000-0000-000000000001']::uuid[]), (select id from sel),
  'La misma selección (en otro orden) se reutiliza');
insert into resultados (t) select is(pg_temp.energia('SELECCION', crear_seleccion_areas('f7100000-0000-0000-0000-000000000001',
  array['f7a00000-0000-0000-0000-000000000002']::uuid[], true)), 2480::numeric, 'Deportes + sin área: (50 + 30) × 31');
insert into resultados (t) select throws_ok($$ select crear_seleccion_areas('f7100000-0000-0000-0000-000000000001', '{}') $$, '22023', null, 'Al menos un área');
reset role;
select pg_temp.login('e9f70000-0000-0000-0000-000000000002');
set local role authenticated;
insert into resultados (t) select is((select count(*) from selecciones_ambito), 0::bigint, 'El jefe de Educación NO ve las selecciones de la gerente');
insert into resultados (t) select is((select count(*) from edificios_de_ambito('SELECCION', (select id from sel))), 0::bigint, 'Ni puede usar la de otro usuario (no le da ningún edificio)');
insert into resultados (t) select throws_ok($$ select crear_seleccion_areas('f7100000-0000-0000-0000-000000000001', array['f7a00000-0000-0000-0000-000000000002']::uuid[]) $$,
  '42501', null, 'Ni crear una con un área que no ve');
reset role;

-- 5. Gestión de áreas (Partner A)
select pg_temp.login('e9f70000-0000-0000-0000-000000000005');
set local role authenticated;
insert into resultados (t) select throws_ok($$ select retirar_area_cliente('f7a00000-0000-0000-0000-000000000001') $$,
  '23503', null, 'No se da de baja un área con usuarios que acceden por ella');
insert into resultados (t) select lives_ok($$ select retirar_area_cliente('f7a00000-0000-0000-0000-000000000002') $$, 'Deportes, sin usuarios, sí');
reset role;
insert into resultados (t) select is((select id_area from edificios where id = 'f7200000-0000-0000-0000-000000000003'), null, 'Y el polideportivo queda sin área');

-- 6. Informe automático del área
select public.preparar_informes(date '2026-11-01');
select pg_temp.login('e9f70000-0000-0000-0000-000000000002');
set local role authenticated;
insert into resultados (t) select is((select array_agg(coalesce(id_area::text, 'cliente')) from informes_cliente where tipo = 'MENSUAL'),
  array['f7a00000-0000-0000-0000-000000000001'], 'El jefe de Educación ve el mensual de su área, no el de todo el cliente');
reset role;

do $$
declare v_total int; v_fallos int; v_detalle text;
begin
  select count(*), count(*) filter (where t like 'not ok%'),
         string_agg(t, E'\n' order by n) filter (where t like 'not ok%')
    into v_total, v_fallos, v_detalle from resultados;
  if v_fallos = 0 and v_total = 38 then
    raise exception 'RESULTADO: % de 38 pruebas OK. Todo correcto (los datos de prueba se han deshecho).', v_total;
  else
    raise exception E'RESULTADO: % pruebas ejecutadas, % FALLAN:\n%', v_total, v_fallos, coalesce(v_detalle, '(faltan pruebas)');
  end if;
end;
$$;
