-- =========================================================
-- INDICADORES DE LA TORRE DE DEMOSTRACIÓN (solo desarrollo y demos) · D64, migración 061
-- Requiere las migraciones 061 y 062 y el edificio DEMO-TORRE (demo_torre.sql).
-- Los indicadores se guardan por día cada 15 minutos (pg_cron «indicadores_15min»): tras ejecutar
-- este script, la ficha tarda unos ciclos en tener los dos años calculados.
-- Pegar entero en el SQL Editor de Supabase y pulsar Run. Se puede repetir.
--
--   · Superficies de los recintos (la torre de ejemplo no las traía) y superficie útil del edificio.
--   · Superficie útil climatizada = la de los recintos con sensor de temperatura, sin sótanos
--     (la misma regla que la propuesta de la plataforma).
--   · Máquinas de climatización con su submedidor y su rendimiento declarado:
--       caldera de condensación (contador de gas de la caldera, rendimiento 95 %)
--       enfriadora de cubierta (cuadro de cubierta · refrigeración, SEER 4,6 y EER 3,1)
--   · Temperatura exterior SIMULADA de los dos últimos años, solo en las horas sin observación
--     real guardada, para que los grados-día tengan datos con el histórico de demostración.
--     Es inventada (clima mediterráneo aproximado): nunca en un edificio real.
-- =========================================================
do $$
declare
  v_edif uuid;
  v_m2 numeric;
  v_gas uuid;
  v_ref uuid;
  v_n integer;
begin
  select id into v_edif from public.edificios where codigo = 'DEMO-TORRE';
  if v_edif is null then
    raise exception 'No existe el edificio DEMO-TORRE: cree antes la torre con demo_torre.sql';
  end if;

  -- 1. Superficies de los recintos (m² útiles) y del edificio
  update public.recintos r set superficie_m2 = x.m2
  from (values ('APARCAMIENTO', 900), ('VESTIBULO', 250), ('CUARTO-CONT', 25), ('LOCAL', 180),
               ('OFICINAS-P1', 520), ('OFICINAS-P2', 680), ('OFICINAS-P3', 680), ('OFICINAS-P4', 680),
               ('OFICINAS-P5', 680), ('ZONA-TEC', 300), ('SALA-CALDERAS', 40)) x(cod, m2),
       public.plantas p
  where r.codigo = x.cod and p.id = r.id_planta and p.id_edificio = v_edif;
  update public.edificios set superficie_util_m2 = (
    select sum(r.superficie_m2) from public.recintos r join public.plantas p on p.id = r.id_planta
    where p.id_edificio = v_edif and r.activo)
  where id = v_edif;

  -- 2. Superficie útil climatizada: recintos con sensor de temperatura, sin sótanos
  select sum(r.superficie_m2) into v_m2
  from public.recintos r
  join public.plantas p on p.id = r.id_planta and p.id_edificio = v_edif and p.activo
  where r.activo and p.nivel >= 0 and coalesce(r.tipo, '') <> 'ZONA_EXTERIOR'
    and exists (select 1 from public.sensores s join public.familias_sensor f on f.id = s.id_familia and f.codigo = 'TEMPERATURA'
                where s.id_recinto = r.id and s.activo);
  update public.edificios set superficie_climatizada_m2 = v_m2 where id = v_edif;

  -- 3. Máquinas de climatización (se rehacen si ya existían)
  select s.id into v_gas from public.sensores s
  where s.codigo = 'GAS-CALDERA' and s.activo and public.obtener_edificio_recinto(s.id_recinto) = v_edif;
  select s.id into v_ref from public.sensores s
  where s.codigo = 'E-CUB-REF' and s.activo and public.obtener_edificio_recinto(s.id_recinto) = v_edif;
  update public.maquinas_climatizacion set activo = false, fecha_baja = now() where id_edificio = v_edif and activo;
  insert into public.maquinas_climatizacion (id_edificio, nombre, tecnologia, servicio, potencia_calor_kw, rendimiento_pct,
                                             fabricante, modelo, id_sensor, id_recinto)
  select v_edif, 'Caldera de condensación', 'CALDERA', 'CALEFACCION', 150, 95, 'Fabricante de ejemplo', 'CND-150', v_gas,
         (select r.id from public.recintos r join public.plantas p on p.id = r.id_planta
          where p.id_edificio = v_edif and r.codigo = 'SALA-CALDERAS');
  insert into public.maquinas_climatizacion (id_edificio, nombre, tecnologia, servicio, potencia_frio_kw, seer, eer,
                                             fabricante, modelo, id_sensor, id_recinto)
  select v_edif, 'Enfriadora de cubierta', 'ENFRIADORA', 'REFRIGERACION', 220, 4.6, 3.1, 'Fabricante de ejemplo', 'ENF-220', v_ref,
         (select r.id from public.recintos r join public.plantas p on p.id = r.id_planta
          where p.id_edificio = v_edif and r.codigo = 'ZONA-TEC');

  -- 4. Temperatura exterior simulada (horas sin observación real de los dos últimos años)
  insert into public.clima_observaciones (id_edificio, fecha_hora, temperatura, humedad)
  select v_edif, h,
         round((16 - 8.5 * cos(2 * pi() * (extract(doy from h) - 20) / 365.0)              -- estación
                + 4 * sin(2 * pi() * (extract(hour from h at time zone 'Europe/Madrid') - 9) / 24.0)   -- día y noche
                + 2.5 * sin(extract(doy from h) * 1.7) * cos(extract(year from h) * 3.1))::numeric, 1),   -- días más fríos o más cálidos
         65
  from generate_series(date_trunc('hour', now()) - interval '730 days', date_trunc('hour', now()) - interval '1 hour', interval '1 hour') h
  on conflict (id_edificio, fecha_hora) do nothing;
  get diagnostics v_n = row_count;

  raise notice 'DEMO-TORRE: % m² climatizados, 2 máquinas de climatización, % horas de temperatura simulada', v_m2, v_n;
end;
$$;

-- Comprobación: días pendientes de calcular y los indicadores del año móvil (completos cuando la cola llega a 0)
select count(*) as dias_pendientes from public.indicadores_pendientes
where id_edificio = (select id from public.edificios where codigo = 'DEMO-TORRE');
select x->>'nombre' as indicador, round((x->>'valor')::numeric, 2) as valor, x->>'unidad' as unidad, x->>'motivo' as motivo
from jsonb_array_elements((select public.indicadores_anuales(id) from public.edificios where codigo = 'DEMO-TORRE')->'indicadores') x;
