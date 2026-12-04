-- VERSIÓN PARA EL SQL EDITOR DE SUPABASE: pegar entero y pulsar Run.
-- Al final sale un mensaje en ROJO a propósito con el resumen;
-- al ser un error, deshace todos los datos de prueba.
-- =========================================================
-- PRUEBAS DE LA BÚSQUEDA DE LA PANTALLA DE CLIENTE (migración 064, D66)
-- Ejecutar con:  npx supabase test db
--
-- Cliente del Partner A con dos edificios (uno en un «Pº de Gràcia», otro en una «Avda. de la Constitución»)
-- y suministros con CUPS, contador y póliza; uno dado de baja. El Partner B tiene su propio cliente.
-- =========================================================
begin;
set search_path = public, extensions;

create temp table resultados (n serial, t text);
grant all on resultados to public;
grant all on sequence resultados_n_seq to public;
select plan(16);

insert into proveedores (id, codigo, nombre) values
  ('f4000000-0000-0000-0000-00000000000a', 'PBA', 'Partner búsqueda A'),
  ('f4000000-0000-0000-0000-00000000000b', 'PBB', 'Partner búsqueda B');
insert into clientes (id, codigo, nombre) values
  ('f4100000-0000-0000-0000-00000000000a', 'PBCA', 'Grupo A'),
  ('f4100000-0000-0000-0000-00000000000b', 'PBCB', 'Cliente B');
insert into proveedores_clientes (id_proveedor, id_cliente) values
  ('f4000000-0000-0000-0000-00000000000a', 'f4100000-0000-0000-0000-00000000000a'),
  ('f4000000-0000-0000-0000-00000000000b', 'f4100000-0000-0000-0000-00000000000b');
insert into edificios (id, id_cliente, codigo, nombre, direccion, codigo_postal, municipio, provincia) values
  ('f4200000-0000-0000-0000-000000000001', 'f4100000-0000-0000-0000-00000000000a', 'BUS-1', 'Residencia Norte', 'Pº de Gràcia, 21', '08008', 'Barcelona', 'Barcelona'),
  ('f4200000-0000-0000-0000-000000000002', 'f4100000-0000-0000-0000-00000000000a', 'BUS-2', 'Centro de día', 'Avda. de la Constitución, 5', '50009', 'Zaragoza', 'Zaragoza'),
  ('f4200000-0000-0000-0000-000000000009', 'f4100000-0000-0000-0000-00000000000b', 'BUS-9', 'Oficinas B', 'Calle Mayor, 1', '41001', 'Sevilla', 'Sevilla');
insert into proveedores_edificios (id_proveedor, id_edificio) values
  ('f4000000-0000-0000-0000-00000000000a', 'f4200000-0000-0000-0000-000000000001'),
  ('f4000000-0000-0000-0000-00000000000a', 'f4200000-0000-0000-0000-000000000002'),
  ('f4000000-0000-0000-0000-00000000000b', 'f4200000-0000-0000-0000-000000000009');
insert into suministros (id, id_edificio, codigo, nombre, tipo, numero_contrato, fecha_inicio, fecha_fin, activo) values
  ('f4300000-0000-0000-0000-000000000001', 'f4200000-0000-0000-0000-000000000001', 'ELEC', 'Electricidad · red', 'ELECTRICIDAD', 'CT-E-2022-01811', date '2022-01-01', null, true),
  ('f4300000-0000-0000-0000-000000000002', 'f4200000-0000-0000-0000-000000000002', 'AGUA', 'Agua de red', 'AGUA', null, date '2022-01-01', null, true),
  ('f4300000-0000-0000-0000-000000000003', 'f4200000-0000-0000-0000-000000000002', 'AGUA-ANT', 'Agua (contador anterior)', 'AGUA', null, date '2018-01-01', date '2021-12-31', false),
  ('f4300000-0000-0000-0000-000000000009', 'f4200000-0000-0000-0000-000000000009', 'ELEC', 'Electricidad', 'ELECTRICIDAD', null, date '2022-01-01', null, true);
insert into suministros_electricidad (id_suministro, cups, contador) values
  ('f4300000-0000-0000-0000-000000000001', 'ES0031405612345678JN0F', 'E-21004587'),
  ('f4300000-0000-0000-0000-000000000009', 'ES0031409999999999AB0F', 'E-77000001');
insert into suministros_agua (id_suministro, contrato, contador) values
  ('f4300000-0000-0000-0000-000000000002', 'PZ-A-0204410', 'A-19.55.1234'),
  ('f4300000-0000-0000-0000-000000000003', 'PZ-A-0204410', 'A-11.00.0042');

insert into auth.users (id, email) values
  ('e9f40000-0000-0000-0000-000000000001', 'a@busqueda.test'), ('e9f40000-0000-0000-0000-000000000003', 'b@busqueda.test');
insert into usuarios (id, auth_user_id, nombre, email, id_rol)
select x.id::uuid, x.auth::uuid, x.nom, x.mail, r.id
from (values ('f4900000-0000-0000-0000-000000000001', 'e9f40000-0000-0000-0000-000000000001', 'Técnica A', 'a@busqueda.test'),
             ('f4900000-0000-0000-0000-000000000003', 'e9f40000-0000-0000-0000-000000000003', 'Técnico B', 'b@busqueda.test')) x(id, auth, nom, mail)
join roles r on r.codigo = 'TECNICO_PARTNER';
insert into usuarios_partners (id_usuario, id_proveedor) values
  ('f4900000-0000-0000-0000-000000000001', 'f4000000-0000-0000-0000-00000000000a'),
  ('f4900000-0000-0000-0000-000000000003', 'f4000000-0000-0000-0000-00000000000b');
create function pg_temp.login(p_auth uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_auth, 'role', 'authenticated', 'aal', 'aal2',
                    'session_id', gen_random_uuid())::text, true);
$$;
-- Códigos de los edificios encontrados y campos que han coincidido
create function pg_temp.edificios(p_texto text) returns text[] language sql as $$
  select coalesce(array_agg(e.codigo order by e.codigo), '{}')
  from jsonb_array_elements(buscar_ambito('CLIENTE', 'f4100000-0000-0000-0000-00000000000a', p_texto)) x
  join edificios e on e.id = (x->>'id_edificio')::uuid;
$$;
create function pg_temp.campos(p_texto text) returns text[] language sql as $$
  select coalesce(array_agg(c->>'campo' order by c->>'campo'), '{}')
  from jsonb_array_elements(buscar_ambito('CLIENTE', 'f4100000-0000-0000-0000-00000000000a', p_texto)) x,
       jsonb_array_elements(x->'coincidencias') c;
$$;

-- 1. Normalización
insert into resultados (t) select is(private.busqueda_texto('Pº de Gràcia, 21'), 'paseo gracia 21', 'Pº = paseo, sin acentos ni preposiciones');
insert into resultados (t) select is(private.busqueda_texto('C/ Major, nº 3'), 'calle major 3', 'C/ = calle');
insert into resultados (t) select is(private.busqueda_texto('Avinguda de l''Estatut'), 'avenida estatut', 'También en catalán');
insert into resultados (t) select is(private.busqueda_codigo('es 0031-4056.1234'), 'ES003140561234', 'En los códigos no cuentan espacios, guiones ni puntos');

-- 2. Partner A busca en su cliente
select pg_temp.login('e9f40000-0000-0000-0000-000000000001');
set local role authenticated;
insert into resultados (t) select is(pg_temp.edificios('paseo gracia'), array['BUS-1'], 'Por dirección, con la abreviatura escrita al revés que en la ficha');
insert into resultados (t) select is(pg_temp.edificios('avenida constitucion zaragoza'), array['BUS-2'], 'Varias palabras en cualquier campo de la dirección');
insert into resultados (t) select is(pg_temp.edificios('gracia paseo'), array['BUS-1'], 'En cualquier orden');
insert into resultados (t) select is(pg_temp.edificios('racia'), '{}'::text[], 'Las palabras se buscan por el principio');
insert into resultados (t) select is(pg_temp.campos('ES 0031 4056 1234 5678'), array['CUPS'], 'CUPS escrito con espacios');
insert into resultados (t) select is(pg_temp.edificios('5678JN0F'), array['BUS-1'], 'O solo con el final del CUPS');
insert into resultados (t) select is(pg_temp.campos('21004587'), array['CONTADOR'], 'Por número de contador');
insert into resultados (t) select is(pg_temp.campos('PZA0204410'), array['CONTRATO', 'CONTRATO'], 'Por póliza: el suministro actual y el de baja con la misma póliza');
insert into resultados (t) select is((select c->>'activo' from jsonb_array_elements(buscar_ambito('CLIENTE', 'f4100000-0000-0000-0000-00000000000a', '11.00.0042')) x,
           jsonb_array_elements(x->'coincidencias') c), 'false', 'También en suministros de baja, marcados como tales');
insert into resultados (t) select is(pg_temp.edificios('ab'), '{}'::text[], 'Menos de 3 caracteres: nada');
insert into resultados (t) select is(pg_temp.edificios('ES0031409999999999AB0F'), '{}'::text[], 'El CUPS de un edificio de otro cliente no aparece');
reset role;

-- 3. Partner B no encuentra los edificios del cliente A por su CUPS
select pg_temp.login('e9f40000-0000-0000-0000-000000000003');
set local role authenticated;
insert into resultados (t) select is(jsonb_array_length(buscar_ambito('PLATAFORMA', null, 'ES0031405612345678JN0F')), 0,
  'El Partner B NO encuentra por su CUPS un edificio que no es suyo');
reset role;

do $$
declare v_total int; v_fallos int; v_detalle text;
begin
  select count(*), count(*) filter (where t like 'not ok%'),
         string_agg(split_part(t, E'
', 1), E'
' order by n) filter (where t like 'not ok%')
    into v_total, v_fallos, v_detalle from resultados;
  if v_fallos = 0 and v_total = 16 then
    raise exception 'RESULTADO: % de 16 pruebas OK. Todo correcto (los datos de prueba se han deshecho).', v_total;
  else
    raise exception E'RESULTADO: % pruebas ejecutadas, % FALLAN:
%', v_total, v_fallos, coalesce(v_detalle, '(faltan pruebas)');
  end if;
end;
$$;
