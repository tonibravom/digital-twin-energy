-- =========================================================
-- DOS EDIFICIOS MÁS PARA EL CLIENTE DE DEMOSTRACIÓN (solo desarrollo y demos) · D65, migración 063
-- Requiere la torre (demo_torre.sql), las migraciones hasta la 063 y la API con el simulador de
-- edificios (edificios.py): cada edificio pide sus puntos con ?edificio=RES o ?edificio=CS.
-- Pegar entero en el SQL Editor de Supabase y pulsar Run.
--
--   · DEMO-RESIDENCIA  Residencia geriátrica, Madrid: abierta las 24 horas; caldera de gas con
--                      solar térmica para ACS y calefacción, bomba de calor reversible, cocina.
--   · DEMO-CENTRO-SALUD Centro de salud, Zaragoza: laborables de 8 a 21 h; bomba de calor
--                      reversible y fotovoltaica de autoconsumo.
-- Los dos son del mismo cliente y Partner que la torre, sin modelo 3D (corte esquemático), con
-- suministros y medidores generales, submedidores, ambiente, máquinas de climatización, superficie
-- climatizada, modalidad BASIC y horario. Usan la misma clave del simulador que la torre: no hay
-- que tocar Render.
-- Datos: la API carga los últimos 30 días (cada 15 minutos) en los siguientes ciclos. Después,
-- ejecute docs/demo_historico_edificio.sql para los dos años de histórico diario de los
-- contadores generales. La temperatura exterior de los dos últimos años se simula aquí (solo en las
-- horas sin observación real), con la misma fórmula que el simulador.
-- Si ya existen, bórrelos antes con demo_limpiar.sql (v_codigo := 'DEMO-RESIDENCIA' o 'DEMO-CENTRO-SALUD').
-- =========================================================

drop table if exists pg_temp.demo_cliente_resultado;
create temp table demo_cliente_resultado (edificio text, dato text, valor text);

create or replace function pg_temp.demo_edificio(p jsonb)
returns void
language plpgsql
as $$
declare
  v_prov uuid; v_cli uuid; v_edif uuid; v_rest uuid; v_torre_rest uuid; v_clave text; v_api text;
  v_disp uuid; v_sum uuid; v_me uuid; v_m2 numeric; v_n integer;
  it jsonb;
begin
  if exists (select 1 from public.edificios where codigo = p->>'codigo') then
    raise exception 'El edificio % ya existe: bórrelo antes con demo_limpiar.sql', p->>'codigo';
  end if;
  -- Organización, conexión y clave del simulador: las de la torre
  select e.id_cliente, pe.id_proveedor into v_cli, v_prov
  from public.edificios e join public.proveedores_edificios pe on pe.id_edificio = e.id and pe.activo
  where e.codigo = 'DEMO-TORRE';
  if v_cli is null then
    raise exception 'No existe el edificio DEMO-TORRE: créelo antes con docs/demo_torre.sql';
  end if;
  select c.id, c.configuracion->>'url' into v_torre_rest, v_api
  from public.conexiones c join public.edificios e on e.id = c.id_edificio
  where e.codigo = 'DEMO-TORRE' and c.codigo = 'API_REST' and c.activo;
  select ds.decrypted_secret into v_clave
  from public.conexiones c join vault.decrypted_secrets ds on ds.id = c.id_secreto where c.id = v_torre_rest;

  insert into public.edificios (id_cliente, codigo, nombre, direccion, codigo_postal, municipio, provincia, latitud, longitud,
                                superficie_construida_m2, numero_plantas, anio_construccion, uso_edificio)
  values (v_cli, p->>'codigo', p->>'nombre', p->>'direccion', p->>'cp', p->>'municipio', p->>'provincia',
          (p->>'lat')::numeric, (p->>'lon')::numeric, (p->>'construida')::numeric,
          pg_catalog.jsonb_array_length(p->'plantas'), (p->>'anio')::integer, p->>'uso')
  returning id into v_edif;
  insert into public.proveedores_edificios (id_proveedor, id_edificio) values (v_prov, v_edif);
  insert into public.modalidades_edificio (id_edificio, modalidad) values (v_edif, 'BASIC');

  -- Plantas y recintos (con su superficie útil)
  insert into public.plantas (id_edificio, codigo, nombre, nivel)
  select v_edif, x->>0, x->>1, (x->>2)::integer from pg_catalog.jsonb_array_elements(p->'plantas') x;
  insert into public.recintos (id_planta, codigo, nombre, superficie_m2, tipo)
  select pl.id, x->>1, x->>2, (x->>3)::numeric, coalesce(nullif(x->>4, ''), 'OTRO')
  from pg_catalog.jsonb_array_elements(p->'recintos') x
  join public.plantas pl on pl.id_edificio = v_edif and pl.codigo = x->>0;

  -- Conexión: la API REST simulada de este edificio, con la clave de la torre
  insert into public.conexiones (id_edificio, id_tipo_conexion, codigo, nombre, configuracion)
  select v_edif, t.id, 'API_REST', 'API REST de medidas (simulada)',
         (select c.configuracion from public.conexiones c where c.id = v_torre_rest)
           || pg_catalog.jsonb_build_object('url', pg_catalog.split_part(v_api, '?', 1) || '?edificio=' || (p->>'simulador'))
  from public.tipos_conexion t where t.codigo = 'API_REST'
  returning id into v_rest;
  if v_clave is not null then
    perform public.guardar_secreto_conexion(v_rest, v_clave);
  end if;

  -- Dispositivos y sensores (cada sensor lee su punto del simulador)
  insert into public.dispositivos (id_recinto, id_conexion, id_tipo_dispositivo, codigo, nombre)
  select rc.id, v_rest, td.id, x->>0, x->>1
  from pg_catalog.jsonb_array_elements(p->'dispositivos') x
  join public.recintos rc on rc.codigo = x->>3
  join public.plantas pl on pl.id = rc.id_planta and pl.id_edificio = v_edif
  join public.tipos_dispositivo td on td.codigo = x->>2;
  insert into public.sensores (id_dispositivo, id_recinto, codigo, nombre, direccion, id_familia, id_naturaleza, id_tratamiento,
                               unidad, id_tipo_energia, id_flujo_energia, funcion_medidor, id_uso_energia, id_parametro_medidor,
                               estado_configuracion)
  select d.id, d.id_recinto, x->>1, x->>2,
         pg_catalog.jsonb_build_object('ruta_valor', 'valor', 'filtro', pg_catalog.jsonb_build_object('punto', x->>1)),
         f.id, n.id, t.id, x->>5, te.id, fe.id, nullif(x->>8, ''), u.id, pm.id, 'PROBADO'
  from pg_catalog.jsonb_array_elements(p->'sensores') x
  join public.dispositivos d on d.codigo = x->>0 and d.id_conexion = v_rest
  join public.familias_sensor f on f.codigo = x->>3
  join public.naturalezas_sensor n on n.codigo = x->>4
  join public.tratamientos_sensor t on t.codigo = case x->>4 when 'ACUMULATIVA' then 'DELTA' else 'PROMEDIO' end
  left join public.tipos_energia te on te.codigo = nullif(x->>6, '')
  left join public.flujos_energia fe on fe.codigo = nullif(x->>7, '')
  left join public.usos_energia u on u.codigo = nullif(x->>9, '')
  left join public.parametros_medidor pm on pm.codigo = nullif(x->>10, '');
  -- Ambiente: temperatura, humedad y CO₂ de cada recinto con sensor
  insert into public.dispositivos (id_recinto, id_conexion, id_tipo_dispositivo, codigo, nombre)
  select rc.id, v_rest, td.id, 'AMB-' || (x->>1), 'Sensor de ambiente · ' || rc.nombre
  from pg_catalog.jsonb_array_elements(p->'ambientes') x
  join public.recintos rc on rc.codigo = x->>0
  join public.plantas pl on pl.id = rc.id_planta and pl.id_edificio = v_edif
  join public.tipos_dispositivo td on td.codigo = 'SENSOR_AMBIENTAL';
  insert into public.sensores (id_dispositivo, id_recinto, codigo, nombre, direccion, id_familia, id_naturaleza, id_tratamiento,
                               unidad, estado_configuracion)
  select d.id, d.id_recinto, 'AMB-' || (x->>1) || '-' || m.suf, m.nom || ' · ' || rc.nombre,
         pg_catalog.jsonb_build_object('ruta_valor', 'valor', 'filtro', pg_catalog.jsonb_build_object('punto', 'AMB-' || (x->>1) || '-' || m.suf)),
         f.id, n.id, t.id, m.uni, 'PROBADO'
  from pg_catalog.jsonb_array_elements(p->'ambientes') x
  join public.dispositivos d on d.codigo = 'AMB-' || (x->>1) and d.id_conexion = v_rest
  join public.recintos rc on rc.id = d.id_recinto
  cross join (values ('T', 'Temperatura', 'TEMPERATURA', '°C'), ('HR', 'Humedad', 'HUMEDAD', '%'), ('CO2', 'CO₂', 'CO2', 'ppm')) m(suf, nom, fam, uni)
  join public.familias_sensor f on f.codigo = m.fam
  join public.naturalezas_sensor n on n.codigo = 'INSTANTANEA'
  join public.tratamientos_sensor t on t.codigo = 'PROMEDIO';

  -- Suministros con su medidor general (D57) e instalaciones de producción (D58)
  for it in select * from pg_catalog.jsonb_array_elements(p->'suministros') loop
    insert into public.suministros (id_edificio, codigo, nombre, tipo, fecha_inicio, comercializadora, distribuidora, numero_contrato,
                                    fecha_alta_contrato, descripcion)
    values (v_edif, it->>'codigo', it->>'nombre', it->>'tipo', date '2022-01-01', it->>'comercializadora', it->>'distribuidora',
            it->>'contrato', date '2022-01-01', it->>'descripcion')
    returning id into v_sum;
    if it->>'tipo' = 'ELECTRICIDAD' then
      insert into public.suministros_electricidad (id_suministro, cups, contador, tipo_contador, fases, tarifa,
        potencia_p1_kw, potencia_p2_kw, potencia_p3_kw, potencia_p4_kw, potencia_p5_kw, potencia_p6_kw, energia_verde)
      values (v_sum, it->>'cups', 'Telegestionado 3F', 'TELEMEDIDA', 'TRIFASICA', '3.0TD',
              (it->>'potencia')::numeric, (it->>'potencia')::numeric, (it->>'potencia')::numeric, (it->>'potencia')::numeric,
              (it->>'potencia')::numeric, (it->>'potencia')::numeric, false);
    elsif it->>'tipo' = 'GAS' then
      insert into public.suministros_gas (id_suministro, cups, contador, tarifa, presion_operacion, unidad_presion)
      values (v_sum, it->>'cups', 'G40', 'RL.4', 22, 'mbar');
    elsif it->>'tipo' = 'AGUA' then
      insert into public.suministros_agua (id_suministro, contrato, contador, caudal_contratado, unidad_caudal, tarifa)
      values (v_sum, it->>'contrato', 'DN50', 12, 'm³/h', 'Uso no doméstico');
    else
      insert into public.suministros_generacion (id_suministro, tecnologia, potencia_nominal_kw, potencia_pico_kw, fecha_puesta_marcha,
        energia_verde, modalidad_autoconsumo, instalador, mantenedor, numero_captadores, tipo_captador, volumen_acumulador_l, caldera_apoyo)
      values (v_sum, it->>'tecnologia', (it->>'potencia')::numeric, nullif(it->>'pico', '')::numeric, date '2022-01-01', true,
              case it->>'tecnologia' when 'FOTOVOLTAICA' then 'CON_EXCEDENTES_COMPENSACION' end,
              'Instalaciones Demo, S.L.', 'Mantenimientos Demo, S.L.',
              case it->>'tecnologia' when 'SOLAR_TERMICA' then 12 end, case it->>'tecnologia' when 'SOLAR_TERMICA' then 'PLANO' end,
              case it->>'tecnologia' when 'SOLAR_TERMICA' then 3000 end,
              case it->>'tecnologia' when 'SOLAR_TERMICA' then 'Caldera de gas de condensación' end);
    end if;
    insert into public.suministros_dispositivos (id_suministro, id_dispositivo, fecha_inicio, medidor_general)
    select v_sum, d.id, date '2022-01-01', true from public.dispositivos d
    where d.codigo = it->>'medidor' and d.id_conexion = v_rest;
  end loop;
  if exists (select 1 from public.suministros where id_edificio = v_edif and tipo = 'GENERACION'
             and exists (select 1 from public.suministros_generacion g where g.id_suministro = suministros.id and g.tecnologia = 'SOLAR_TERMICA')) then
    insert into public.repartos_uso_edificio (id_edificio, tipo_energia, id_uso_energia, porcentaje)
    select v_edif, 'CALOR_RENOVABLE', u.id, 100 from public.usos_energia u where u.codigo = 'HVAC_CALEFACCION_ACS';
  end if;

  -- Magnitudes del edificio y el sensor que las alimenta
  for it in select * from pg_catalog.jsonb_array_elements(p->'magnitudes') loop
    insert into public.magnitudes_edificio (id_edificio, id_magnitud, ambito)
    select v_edif, m.id, 'EDIFICIO' from public.magnitudes m where m.codigo = it->>0
    returning id into v_me;
    insert into public.magnitudes_fuentes (id_magnitud_edificio, id_sensor)
    select v_me, s.id from public.sensores s join public.dispositivos d on d.id = s.id_dispositivo and d.id_conexion = v_rest
    where s.codigo = it->>1 and s.activo;
  end loop;

  -- Horario y calendario
  insert into public.horarios_tipo_edificio (id_edificio, dia_semana, laborable, hora_inicio, hora_fin)
  select v_edif, d, d = any (array(select pg_catalog.jsonb_array_elements_text(p->'laborables')::integer)),
         case when d = any (array(select pg_catalog.jsonb_array_elements_text(p->'laborables')::integer)) then (p->>'hora_inicio')::time end,
         case when d = any (array(select pg_catalog.jsonb_array_elements_text(p->'laborables')::integer)) then (p->>'hora_fin')::time end
  from pg_catalog.generate_series(1, 7) d;
  perform public.generar_calendario(v_edif, extract(year from current_date)::integer, false, true);
  perform public.generar_calendario(v_edif, extract(year from current_date)::integer + 1);

  -- Superficie útil y climatizada (recintos con sensor de temperatura, sin sótanos) y máquinas de climatización
  update public.edificios set superficie_util_m2 = (
    select sum(r.superficie_m2) from public.recintos r join public.plantas pl on pl.id = r.id_planta where pl.id_edificio = v_edif)
  where id = v_edif;
  select sum(r.superficie_m2) into v_m2
  from public.recintos r join public.plantas pl on pl.id = r.id_planta and pl.id_edificio = v_edif
  where pl.nivel >= 0 and exists (select 1 from public.sensores s join public.familias_sensor f on f.id = s.id_familia and f.codigo = 'TEMPERATURA'
                                  where s.id_recinto = r.id and s.activo);
  update public.edificios set superficie_climatizada_m2 = v_m2, estado = 'OPERATIVO' where id = v_edif;
  for it in select * from pg_catalog.jsonb_array_elements(p->'maquinas') loop
    insert into public.maquinas_climatizacion (id_edificio, nombre, tecnologia, servicio, potencia_calor_kw, potencia_frio_kw,
                                               scop, seer, rendimiento_pct, fabricante, modelo, id_sensor, id_recinto)
    select v_edif, it->>'nombre', it->>'tecnologia', it->>'servicio', nullif(it->>'calor_kw', '')::numeric, nullif(it->>'frio_kw', '')::numeric,
           nullif(it->>'scop', '')::numeric, nullif(it->>'seer', '')::numeric, nullif(it->>'rendimiento', '')::numeric,
           'Fabricante de ejemplo', it->>'modelo',
           (select s.id from public.sensores s join public.dispositivos d on d.id = s.id_dispositivo and d.id_conexion = v_rest
            where s.codigo = it->>'sensor'),
           (select r.id from public.recintos r join public.plantas pl on pl.id = r.id_planta and pl.id_edificio = v_edif
            where r.codigo = it->>'recinto');
  end loop;

  -- Temperatura exterior simulada de los dos últimos años (la misma fórmula que el simulador de la API)
  insert into public.clima_observaciones (id_edificio, fecha_hora, temperatura, humedad)
  select v_edif, h,
         round(((p->>'t_media')::numeric - (p->>'t_amplitud')::numeric * cos(2 * pi() * (extract(doy from l) - 20) / 365.0)
                + 2.5 * sin(extract(doy from l) * 1.7) * cos(extract(year from l) * 3.1)
                + 4 * sin(2 * pi() * (extract(hour from l) - 9) / 24.0))::numeric, 1),
         60
  from pg_catalog.generate_series(pg_catalog.date_trunc('hour', pg_catalog.now()) - interval '730 days',
                                  pg_catalog.date_trunc('hour', pg_catalog.now()) - interval '1 hour', interval '1 hour') h
  cross join lateral (select h at time zone 'Europe/Madrid' as l) z
  on conflict (id_edificio, fecha_hora) do nothing;
  get diagnostics v_n = row_count;

  -- 30 días de datos cada 15 minutos (la tarea periódica de la API los va cargando)
  perform public.solicitar_recuperacion(v_rest, current_date - 30);

  insert into demo_cliente_resultado values
    (p->>'codigo', 'Superficie climatizada', v_m2 || ' m²'),
    (p->>'codigo', 'Sensores', (select count(*) from public.sensores s join public.dispositivos d on d.id = s.id_dispositivo
                                 where d.id_conexion = v_rest)::text),
    (p->>'codigo', 'Clave del simulador', case when v_clave is null then 'NO ENCONTRADA: guárdela en la conexión API_REST' else 'la de la torre' end),
    (p->>'codigo', 'Horas de temperatura simulada', v_n::text);
end;
$$;

-- Residencia geriátrica (Madrid)
select pg_temp.demo_edificio($json${
  "codigo": "DEMO-RESIDENCIA", "nombre": "Residencia geriátrica de demostración", "simulador": "RES",
  "direccion": "Calle de la Demostración, 12", "cp": "28010", "municipio": "Madrid", "provincia": "Madrid",
  "lat": 40.4372, "lon": -3.6965, "construida": 4800, "anio": 2004, "uso": "Residencial sanitario",
  "t_media": 15.0, "t_amplitud": 10.5,
  "plantas": [["SOT", "Sótano", -1], ["P0", "Planta baja", 0], ["P1", "Planta 1", 1], ["P2", "Planta 2", 2], ["CUB", "Cubierta", 3]],
  "recintos": [["SOT", "SALA-CALDERAS", "Sala de calderas", 60, "SALA_TECNICA"], ["SOT", "ALMACEN", "Almacén", 140, "ALMACEN"],
               ["P0", "RECEPCION", "Recepción", 120, ""], ["P0", "COMEDOR", "Comedor", 320, ""], ["P0", "COCINA", "Cocina", 120, ""],
               ["P0", "LAVANDERIA", "Lavandería", 90, ""], ["P0", "SALA", "Sala de estar", 260, ""], ["P0", "ENF", "Enfermería", 110, ""],
               ["P1", "HAB1", "Habitaciones planta 1", 1350, "HABITACION"], ["P2", "HAB2", "Habitaciones planta 2", 1350, "HABITACION"],
               ["CUB", "CUBIERTA", "Cubierta técnica", 400, "CUBIERTA"]],
  "dispositivos": [["CONT-GEN", "Contador general", "CONTADOR_ENERGIA", "RECEPCION"], ["GAS-GEN", "Contador de gas", "CONTADOR_ENERGIA", "SALA-CALDERAS"],
                   ["AGUA-GEN", "Contador de agua", "CONTADOR_ENERGIA", "SALA-CALDERAS"], ["ST-CONT", "Contador solar térmico", "CONTADOR_ENERGIA", "CUBIERTA"],
                   ["SUB-CLIMA", "Submedidor bomba de calor", "CONTADOR_ENERGIA", "CUBIERTA"], ["SUB-ALUM", "Submedidor de alumbrado", "CONTADOR_ENERGIA", "RECEPCION"],
                   ["SUB-COCINA", "Submedidor de cocina", "CONTADOR_ENERGIA", "COCINA"]],
  "sensores": [["CONT-GEN", "CONT-GENERAL", "Contador general · importación de la red", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "CONSUMO", "GENERAL", "", "ENERGIA_ACTIVA_IMPORTADA"],
               ["CONT-GEN", "POT-GENERAL", "Potencia del contador general", "POTENCIA", "INSTANTANEA", "kW", "ELECTRICIDAD", "CONSUMO", "", "", "POTENCIA_ACTIVA"],
               ["CONT-GEN", "FP-GENERAL", "Factor de potencia del contador general", "FACTOR_POTENCIA", "INSTANTANEA", "-", "ELECTRICIDAD", "CONSUMO", "", "", "FACTOR_POTENCIA"],
               ["GAS-GEN", "GAS-CALDERA", "Contador de gas de la caldera", "OTRA", "ACUMULATIVA", "m³", "GAS", "CONSUMO", "USO", "HVAC_CALEFACCION_ACS", "CONSUMO_GAS"],
               ["AGUA-GEN", "AGUA-CONT", "Contador de agua", "OTRA", "ACUMULATIVA", "m³", "AGUA", "CONSUMO", "", "", "CONSUMO_AGUA"],
               ["ST-CONT", "ST-ENERGIA", "Energía solar térmica", "ENERGIA", "ACUMULATIVA", "kWh", "TERMICA", "GENERACION", "", "", "ST_ENERGIA"],
               ["ST-CONT", "ST-POT", "Potencia solar térmica", "POTENCIA", "INSTANTANEA", "kW", "TERMICA", "GENERACION", "", "", "ST_POTENCIA"],
               ["SUB-CLIMA", "E-CLIMA", "Bomba de calor · energía", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "CONSUMO", "USO", "HVAC_CLIMATIZACION", ""],
               ["SUB-ALUM", "E-ALUM", "Alumbrado · energía", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "CONSUMO", "USO", "ILUMINACION", ""],
               ["SUB-COCINA", "E-COCINA", "Cocina · energía", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "CONSUMO", "USO", "SERVICIOS_COMUNES", ""]],
  "ambientes": [["HAB1", "HAB1"], ["HAB2", "HAB2"], ["COMEDOR", "COMEDOR"], ["SALA", "SALA"], ["ENF", "ENF"]],
  "suministros": [
    {"codigo": "ELEC-RED", "nombre": "Electricidad · red", "tipo": "ELECTRICIDAD", "medidor": "CONT-GEN", "cups": "ES0000000000000011DM0F", "potencia": 120,
     "comercializadora": "Comercializadora Demo Energía, S.A.", "distribuidora": "Distribuidora Demo Redes, S.A.", "contrato": "CT-E-2022-01811"},
    {"codigo": "GAS-RED", "nombre": "Gas natural", "tipo": "GAS", "medidor": "GAS-GEN", "cups": "ES0000000000000012DM",
     "comercializadora": "Comercializadora Demo Gas, S.L.", "distribuidora": "Distribuidora Demo Gas, S.A.", "contrato": "CT-G-2022-07720"},
    {"codigo": "AGUA-RED", "nombre": "Agua de red", "tipo": "AGUA", "medidor": "AGUA-GEN",
     "comercializadora": "Aguas Demo, S.A.", "distribuidora": "Aguas Demo, S.A.", "contrato": "PZ-A-0102291"},
    {"codigo": "ST-CUB", "nombre": "Solar térmica ACS", "tipo": "GENERACION", "medidor": "ST-CONT", "tecnologia": "SOLAR_TERMICA", "potencia": 16.8,
     "descripcion": "Apoyo a la caldera para agua caliente sanitaria y calefacción"}],
  "magnitudes": [["CONSUMO_ELECTRICIDAD", "CONT-GENERAL"], ["CONSUMO_GAS", "GAS-CALDERA"], ["CONSUMO_AGUA", "AGUA-CONT"],
                 ["GENERACION_SOLAR_TERMICA", "ST-ENERGIA"], ["POTENCIA_TOTAL", "POT-GENERAL"], ["FACTOR_POTENCIA", "FP-GENERAL"]],
  "laborables": [1, 2, 3, 4, 5, 6, 7], "hora_inicio": "00:00", "hora_fin": "23:59",
  "maquinas": [
    {"nombre": "Caldera de condensación", "tecnologia": "CALDERA", "servicio": "CALEFACCION", "calor_kw": 250, "rendimiento": 96, "modelo": "CND-250", "sensor": "GAS-CALDERA", "recinto": "SALA-CALDERAS"},
    {"nombre": "Bomba de calor reversible", "tecnologia": "BOMBA_CALOR", "servicio": "REVERSIBLE", "calor_kw": 140, "frio_kw": 160, "scop": 3.4, "seer": 4.1, "modelo": "BCR-160", "sensor": "E-CLIMA", "recinto": "CUBIERTA"}]
}$json$::jsonb);

-- Centro de salud (Zaragoza)
select pg_temp.demo_edificio($json${
  "codigo": "DEMO-CENTRO-SALUD", "nombre": "Centro de salud de demostración", "simulador": "CS",
  "direccion": "Avenida de la Demostración, 45", "cp": "50009", "municipio": "Zaragoza", "provincia": "Zaragoza",
  "lat": 41.6435, "lon": -0.8925, "construida": 2100, "anio": 2011, "uso": "Sanitario",
  "t_media": 15.5, "t_amplitud": 9.5,
  "plantas": [["P0", "Planta baja", 0], ["P1", "Planta 1", 1], ["CUB", "Cubierta", 2]],
  "recintos": [["P0", "RECEPCION", "Recepción y admisión", 90, ""], ["P0", "CONS1", "Consultas planta baja", 520, ""],
               ["P0", "ESPERA", "Sala de espera", 260, ""], ["P0", "URG", "Atención continuada", 180, ""],
               ["P1", "CONS2", "Consultas planta 1", 560, ""], ["P1", "ADMIN", "Administración", 140, "OFICINA"],
               ["CUB", "CUBIERTA", "Cubierta técnica", 300, "CUBIERTA"]],
  "dispositivos": [["CONT-GEN", "Contador general", "CONTADOR_ENERGIA", "RECEPCION"], ["AGUA-GEN", "Contador de agua", "CONTADOR_ENERGIA", "RECEPCION"],
                   ["FV-INV", "Inversor fotovoltaico", "INVERSOR_SOLAR", "CUBIERTA"], ["SUB-CLIMA", "Submedidor bomba de calor", "CONTADOR_ENERGIA", "CUBIERTA"],
                   ["SUB-ALUM", "Submedidor de alumbrado", "CONTADOR_ENERGIA", "RECEPCION"]],
  "sensores": [["CONT-GEN", "CONT-GENERAL", "Contador general · importación de la red", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "CONSUMO", "GENERAL", "", "ENERGIA_ACTIVA_IMPORTADA"],
               ["CONT-GEN", "EXP-GENERAL", "Contador general · exportación a la red", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "EXPORTACION", "GENERAL", "", "ENERGIA_ACTIVA_EXPORTADA"],
               ["CONT-GEN", "POT-GENERAL", "Potencia del contador general", "POTENCIA", "INSTANTANEA", "kW", "ELECTRICIDAD", "CONSUMO", "", "", "POTENCIA_ACTIVA"],
               ["CONT-GEN", "FP-GENERAL", "Factor de potencia del contador general", "FACTOR_POTENCIA", "INSTANTANEA", "-", "ELECTRICIDAD", "CONSUMO", "", "", "FACTOR_POTENCIA"],
               ["AGUA-GEN", "AGUA-CONT", "Contador de agua", "OTRA", "ACUMULATIVA", "m³", "AGUA", "CONSUMO", "", "", "CONSUMO_AGUA"],
               ["FV-INV", "FV-PROD", "Producción fotovoltaica", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "GENERACION", "", "", "FV_ENERGIA"],
               ["FV-INV", "FV-POT", "Potencia fotovoltaica", "POTENCIA", "INSTANTANEA", "kW", "ELECTRICIDAD", "GENERACION", "", "", "FV_POTENCIA"],
               ["SUB-CLIMA", "E-CLIMA", "Bomba de calor · energía", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "CONSUMO", "USO", "HVAC_CLIMATIZACION", ""],
               ["SUB-ALUM", "E-ALUM", "Alumbrado · energía", "ENERGIA", "ACUMULATIVA", "kWh", "ELECTRICIDAD", "CONSUMO", "USO", "ILUMINACION", ""]],
  "ambientes": [["CONS1", "CONS1"], ["CONS2", "CONS2"], ["ESPERA", "ESPERA"], ["URG", "URG"]],
  "suministros": [
    {"codigo": "ELEC-RED", "nombre": "Electricidad · red", "tipo": "ELECTRICIDAD", "medidor": "CONT-GEN", "cups": "ES0000000000000021DM0F", "potencia": 80,
     "comercializadora": "Comercializadora Demo Energía, S.A.", "distribuidora": "Distribuidora Demo Redes, S.A.", "contrato": "CT-E-2022-03342"},
    {"codigo": "AGUA-RED", "nombre": "Agua de red", "tipo": "AGUA", "medidor": "AGUA-GEN",
     "comercializadora": "Aguas Demo, S.A.", "distribuidora": "Aguas Demo, S.A.", "contrato": "PZ-A-0204410"},
    {"codigo": "FV-CUB", "nombre": "FV cubierta", "tipo": "GENERACION", "medidor": "FV-INV", "tecnologia": "FOTOVOLTAICA", "potencia": 22, "pico": 24.3,
     "descripcion": "Autoconsumo con excedentes en la cubierta"}],
  "magnitudes": [["CONSUMO_ELECTRICIDAD", "CONT-GENERAL"], ["ENERGIA_EXPORTADA", "EXP-GENERAL"], ["GENERACION_FOTOVOLTAICA", "FV-PROD"],
                 ["CONSUMO_AGUA", "AGUA-CONT"], ["POTENCIA_TOTAL", "POT-GENERAL"], ["FACTOR_POTENCIA", "FP-GENERAL"]],
  "laborables": [1, 2, 3, 4, 5], "hora_inicio": "08:00", "hora_fin": "21:00",
  "maquinas": [
    {"nombre": "Bomba de calor reversible", "tecnologia": "BOMBA_CALOR", "servicio": "REVERSIBLE", "calor_kw": 90, "frio_kw": 105, "scop": 3.6, "seer": 4.4, "modelo": "BCR-105", "sensor": "E-CLIMA", "recinto": "CUBIERTA"}]
}$json$::jsonb);

-- La torre también como operativa (para el color del mapa)
update public.edificios set estado = 'OPERATIVO' where codigo = 'DEMO-TORRE' and estado = 'PENDIENTE_PARAMETRIZACION';

select edificio as "Edificio", dato as "Dato", valor as "Valor" from demo_cliente_resultado order by 1, 2;
