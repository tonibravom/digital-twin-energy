-- VERSIÓN PARA EL SQL EDITOR DE SUPABASE: pegar entero y pulsar Run.
-- Al final sale un mensaje en ROJO a propósito con el resumen;
-- al ser un error, deshace todos los datos de prueba.
-- =========================================================
-- PRUEBAS DEL CONFORT EN EL AMBIENTE (migración 067, D70)
-- Rangos por edificio (RITE por defecto), estados de confort de temperatura, humedad y CO₂,
-- entretiempo y ambiente_edificio con eficiencia y confort a la vez.
-- =========================================================
begin;
set search_path = public, extensions;

create temp table resultados (n serial, t text);
grant all on resultados to public;
grant all on sequence resultados_n_seq to public;
select plan(14);

insert into clientes (id, codigo, nombre) values ('f6100000-0000-0000-0000-000000000001', 'CFC', 'Cliente confort');
insert into edificios (id, id_cliente, codigo, nombre, zona_horaria) values
  ('f6200000-0000-0000-0000-000000000001', 'f6100000-0000-0000-0000-000000000001', 'CFE', 'Edificio confort', 'Europe/Madrid');
insert into plantas (id, id_edificio, codigo, nombre, nivel) values
  ('f6300000-0000-0000-0000-000000000001', 'f6200000-0000-0000-0000-000000000001', 'P0', 'Planta baja', 0);
insert into recintos (id, id_planta, codigo, nombre) values
  ('f6400000-0000-0000-0000-000000000001', 'f6300000-0000-0000-0000-000000000001', 'HAB', 'Habitación');
insert into conexiones (id, id_edificio, id_tipo_conexion, codigo, nombre)
select 'f6700000-0000-0000-0000-000000000001', 'f6200000-0000-0000-0000-000000000001', id, 'HTTP', 'Pasarela'
from tipos_conexion where codigo = 'ENVIO_HTTP';
insert into sensores (id, id_conexion, id_recinto, id_familia, id_naturaleza, id_tratamiento, codigo, nombre, unidad, direccion)
select x.id::uuid, 'f6700000-0000-0000-0000-000000000001', 'f6400000-0000-0000-0000-000000000001', f.id, n.id, t.id, x.cod, x.cod, x.uni,
       jsonb_build_object('clave', x.cod)
from (values ('f6800000-0000-0000-0000-000000000001', 'T', 'TEMPERATURA', '°C'),
             ('f6800000-0000-0000-0000-000000000002', 'H', 'HUMEDAD', '%'),
             ('f6800000-0000-0000-0000-000000000003', 'C', 'CO2', 'ppm')) x(id, cod, fam, uni)
join familias_sensor f on f.codigo = x.fam
join naturalezas_sensor n on n.codigo = 'INSTANTANEA'
join tratamientos_sensor t on t.codigo = 'PROMEDIO';
-- Invierno todo el año para la prueba: 22,5 °C, 35 % de humedad y 1.100 ppm de CO₂
insert into estado_comunicacion (id_sensor, estado, ultima_lectura, ultimo_valor, fecha_cambio_estado, umbral_minutos) values
  ('f6800000-0000-0000-0000-000000000001', 'COMUNICANDO', now(), 22.5, now(), 30),
  ('f6800000-0000-0000-0000-000000000002', 'COMUNICANDO', now(), 35, now(), 30),
  ('f6800000-0000-0000-0000-000000000003', 'COMUNICANDO', now(), 1100, now(), 30);
update edificios set invierno_desde = '01-01', invierno_hasta = '12-31' where id = 'f6200000-0000-0000-0000-000000000001';

-- 1. Rangos por defecto (RITE) y entretiempo
insert into resultados (t) select is((select array[confort_invierno_min, confort_invierno_max, confort_verano_min, confort_verano_max]
           from edificios where id = 'f6200000-0000-0000-0000-000000000001'),
  array[21, 23, 23, 25]::numeric[], 'Por defecto, RITE: invierno 21–23 °C y verano 23–25 °C');
insert into resultados (t) select is((select array[humedad_invierno_min, humedad_invierno_max, humedad_verano_min, humedad_verano_max, co2_confort_max]
           from edificios where id = 'f6200000-0000-0000-0000-000000000001'),
  array[40, 50, 45, 60, 900]::numeric[], 'Humedad 40–50 % y 45–60 %; CO₂ 900 ppm');
insert into resultados (t) select is((select array[t_min, t_max, hr_min, hr_max] from private.rangos_confort('f6200000-0000-0000-0000-000000000001', null)),
  array[21, 25, 40, 60]::numeric[], 'En entretiempo, de la mínima de invierno a la máxima de verano');
insert into resultados (t) select throws_ok($$ update edificios set confort_invierno_min = 24 where id = 'f6200000-0000-0000-0000-000000000001' $$,
  '23514', null, 'La mínima de confort tiene que ser menor que la máxima');

-- 2. Estados de confort (dos sentidos)
insert into resultados (t) select is(confort_temperatura(18.9, 21, 23) || '/' || confort_temperatura(20.9, 21, 23) || '/' || confort_temperatura(21, 21, 23)
          || '/' || confort_temperatura(23, 21, 23) || '/' || confort_temperatura(25, 21, 23) || '/' || confort_temperatura(25.1, 21, 23),
  'MUY_FRIO/FRIO/CONFORT/CONFORT/CALOR/MUY_CALOR', 'Temperatura: dos grados más allá del rango, muy frío o muy calor');
insert into resultados (t) select is(confort_humedad(39, 40, 50) || '/' || confort_humedad(45, 40, 50) || '/' || confort_humedad(51, 40, 50),
  'SECO/CONFORT/HUMEDO', 'Humedad: seco, confort, húmedo');
insert into resultados (t) select is(confort_co2(900, 900) || '/' || confort_co2(1300, 900) || '/' || confort_co2(1301, 900),
  'CONFORT/ALTO/MUY_ALTO', 'CO₂: hasta el máximo, 400 ppm más y por encima');
insert into resultados (t) select is(confort_temperatura(null, 21, 23), null, 'Sin valor, sin estado');

-- 3. Ambiente del edificio: eficiencia y confort a la vez
create function pg_temp.amb() returns jsonb language sql as $$ select ambiente_edificio('f6200000-0000-0000-0000-000000000001') $$;
insert into resultados (t) select is(pg_temp.amb()->'confort', '{"co2_max": 900, "humedad_max": 50.0, "humedad_min": 40.0, "temperatura_max": 23.0, "temperatura_min": 21.0}'::jsonb,
  'Devuelve el rango de confort de la temporada');
insert into resultados (t) select is(pg_temp.amb()->'recintos'->0->'temperatura'->>'estado', 'ALTO', 'A 22,5 °C en invierno con Te 19: desvío alto, más de 2,5 °C (eficiencia)…');
insert into resultados (t) select is(pg_temp.amb()->'recintos'->0->'temperatura'->>'confort', 'CONFORT', '… y en confort (21–23 °C): confort con derroche');
insert into resultados (t) select is(pg_temp.amb()->'recintos'->0->'humedad'->>'confort', 'SECO', 'Humedad del 35 %: seco');
insert into resultados (t) select is(pg_temp.amb()->'recintos'->0->'co2'->>'confort', 'ALTO', 'CO₂ de 1.100 ppm: alto');

-- 4. Otro país u otro uso: el rango se cambia por edificio
update edificios set confort_invierno_min = 22, confort_invierno_max = 24 where id = 'f6200000-0000-0000-0000-000000000001';
insert into resultados (t) select is(pg_temp.amb()->'recintos'->0->'temperatura'->>'confort', 'CONFORT', 'Con un rango de 22–24 °C sigue en confort');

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
