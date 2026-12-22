-- =========================================================
-- 067 · Confort además de eficiencia en el ambiente (D70, 22/12/2026)
--
-- Revisa D55: la pestaña Ambiente valoraba la temperatura solo por eficiencia. Ahora el usuario elige ver
-- por EFICIENCIA (lo que había), por CONFORT o AMBOS (cuadrante confort × eficiencia; en la web).
--
--  · La eficiencia es de un sentido (en invierno solo derrocha el exceso de calor; en verano, el de frío).
--  · El confort es de dos sentidos: molesta el frío y el calor. Cinco tramos:
--      MUY_FRIO (< mín − 2) · FRIO (< mín) · CONFORT (mín–máx) · CALOR (> máx) · MUY_CALOR (> máx + 2)
--    Humedad: SECO · CONFORT · HUMEDO. CO₂: CONFORT (≤ máx) · ALTO (≤ máx + 400) · MUY_ALTO.
--  · Rangos por edificio (la plataforma se usará en otros países; se editarán en la configuración del
--    edificio). Por defecto, RITE (IT 1.1.4.1.2): invierno 21–23 °C y HR 40–50 %; verano 23–25 °C y HR
--    45–60 %. CO₂: 900 ppm (calidad de aire IDA 2 del RITE, 500 ppm sobre un exterior de unos 400 ppm).
--  · En entretiempo el confort también se valora: de la mínima de invierno a la máxima de verano
--    (21–25 °C y 40–60 % por defecto). La eficiencia, no (como hasta ahora).
--  · ambiente_edificio añade el rango de confort de la temporada y el estado de confort de cada valor
--    y de cada volumen del 3D. El informe mensual separa «% en confort» y «% eficiente».
-- =========================================================
begin;

-- 1. Rangos de confort del edificio (RITE por defecto)
alter table public.edificios
  add column if not exists confort_invierno_min numeric(4,1) not null default 21,
  add column if not exists confort_invierno_max numeric(4,1) not null default 23,
  add column if not exists confort_verano_min numeric(4,1) not null default 23,
  add column if not exists confort_verano_max numeric(4,1) not null default 25,
  add column if not exists humedad_invierno_min numeric(4,1) not null default 40,
  add column if not exists humedad_invierno_max numeric(4,1) not null default 50,
  add column if not exists humedad_verano_min numeric(4,1) not null default 45,
  add column if not exists humedad_verano_max numeric(4,1) not null default 60,
  add column if not exists co2_confort_max integer not null default 900;
alter table public.edificios drop constraint if exists edificios_confort_ck;
alter table public.edificios add constraint edificios_confort_ck check (
  confort_invierno_min < confort_invierno_max and confort_verano_min < confort_verano_max
  and confort_invierno_min between 10 and 35 and confort_invierno_max between 10 and 35
  and confort_verano_min between 10 and 35 and confort_verano_max between 10 and 35
  and humedad_invierno_min < humedad_invierno_max and humedad_verano_min < humedad_verano_max
  and humedad_invierno_min between 0 and 100 and humedad_invierno_max between 0 and 100
  and humedad_verano_min between 0 and 100 and humedad_verano_max between 0 and 100
  and co2_confort_max between 400 and 5000);
comment on column public.edificios.confort_invierno_min is 'Confort (D70): temperatura mínima de confort en invierno, °C (RITE: 21).';
comment on column public.edificios.confort_invierno_max is 'Confort (D70): temperatura máxima de confort en invierno, °C (RITE: 23).';
comment on column public.edificios.confort_verano_min is 'Confort (D70): temperatura mínima de confort en verano, °C (RITE: 23).';
comment on column public.edificios.confort_verano_max is 'Confort (D70): temperatura máxima de confort en verano, °C (RITE: 25).';
comment on column public.edificios.co2_confort_max is 'Confort (D70): CO₂ máximo, ppm (900: IDA 2 del RITE con un exterior de unos 400 ppm).';

-- 2. Rango de la temporada (entretiempo: de la mínima de invierno a la máxima de verano)
create or replace function private.rangos_confort(p_id_edificio uuid, p_temporada text,
  out t_min numeric, out t_max numeric, out hr_min numeric, out hr_max numeric, out co2_max integer)
language sql
stable
security definer
set search_path = ''
as $$
  select case p_temporada when 'INVIERNO' then e.confort_invierno_min when 'VERANO' then e.confort_verano_min
              else least(e.confort_invierno_min, e.confort_verano_min) end,
         case p_temporada when 'INVIERNO' then e.confort_invierno_max when 'VERANO' then e.confort_verano_max
              else greatest(e.confort_invierno_max, e.confort_verano_max) end,
         case p_temporada when 'INVIERNO' then e.humedad_invierno_min when 'VERANO' then e.humedad_verano_min
              else least(e.humedad_invierno_min, e.humedad_verano_min) end,
         case p_temporada when 'INVIERNO' then e.humedad_invierno_max when 'VERANO' then e.humedad_verano_max
              else greatest(e.humedad_invierno_max, e.humedad_verano_max) end,
         e.co2_confort_max
  from public.edificios e where e.id = p_id_edificio;
$$;
revoke all on function private.rangos_confort(uuid, text) from public, anon;
grant execute on function private.rangos_confort(uuid, text) to authenticated, service_role;

-- 3. Estados de confort
create or replace function public.confort_temperatura(p_valor numeric, p_min numeric, p_max numeric)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_valor is null or p_min is null or p_max is null then null
              when p_valor < p_min - 2 then 'MUY_FRIO'
              when p_valor < p_min then 'FRIO'
              when p_valor <= p_max then 'CONFORT'
              when p_valor <= p_max + 2 then 'CALOR'
              else 'MUY_CALOR' end;
$$;

create or replace function public.confort_humedad(p_valor numeric, p_min numeric, p_max numeric)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_valor is null or p_min is null or p_max is null then null
              when p_valor < p_min then 'SECO' when p_valor <= p_max then 'CONFORT' else 'HUMEDO' end;
$$;

create or replace function public.confort_co2(p_valor numeric, p_max integer)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_valor is null or p_max is null then null
              when p_valor <= p_max then 'CONFORT' when p_valor <= p_max + 400 then 'ALTO' else 'MUY_ALTO' end;
$$;

-- 4. Ambiente: además de la eficiencia, el confort de cada valor (D70)
create or replace function public.ambiente_edificio(p_id_edificio uuid)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_edif record;
  v_temporada text;
  v_eficiencia numeric;
  v_c record;
  v_res jsonb;
  v_volumenes jsonb;
begin
  select e.id, e.zona_horaria, e.temp_eficiencia_invierno, e.temp_eficiencia_verano
    into v_edif from public.edificios e where e.id = p_id_edificio;
  if v_edif.id is null then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  v_temporada := public.temporada_edificio(p_id_edificio, (pg_catalog.now() at time zone v_edif.zona_horaria)::date);
  v_eficiencia := case v_temporada when 'INVIERNO' then v_edif.temp_eficiencia_invierno
                                   when 'VERANO' then v_edif.temp_eficiencia_verano end;
  -- Rangos de confort de la temporada (D70)
  select * into v_c from private.rangos_confort(p_id_edificio, v_temporada);

  with valores as (
    select r.id as id_recinto, r.nombre as recinto, p.nombre as planta, p.nivel, f.codigo as familia,
           avg(ec.ultimo_valor) as valor, max(ec.ultima_lectura) as ultima_lectura
    from public.sensores s
    join public.familias_sensor f on f.id = s.id_familia and f.codigo in ('TEMPERATURA', 'HUMEDAD', 'CO2')
    join public.recintos r on r.id = s.id_recinto
    join public.plantas p on p.id = r.id_planta and p.id_edificio = p_id_edificio
    left join public.estado_comunicacion ec on ec.id_sensor = s.id
    where s.activo
    group by r.id, r.nombre, p.nombre, p.nivel, f.codigo
  ),
  por_recinto as (
    select id_recinto, recinto, planta, nivel,
      max(valor) filter (where familia = 'TEMPERATURA') as t,
      max(ultima_lectura) filter (where familia = 'TEMPERATURA') as t_fecha,
      bool_or(familia = 'TEMPERATURA') as hay_t,
      max(valor) filter (where familia = 'HUMEDAD') as h,
      max(ultima_lectura) filter (where familia = 'HUMEDAD') as h_fecha,
      bool_or(familia = 'HUMEDAD') as hay_h,
      max(valor) filter (where familia = 'CO2') as c,
      max(ultima_lectura) filter (where familia = 'CO2') as c_fecha,
      bool_or(familia = 'CO2') as hay_c
    from valores
    group by id_recinto, recinto, planta, nivel
  )
  select pg_catalog.jsonb_build_object(
    'temporada', v_temporada,
    'temperatura_eficiencia', v_eficiencia,
    'confort', pg_catalog.jsonb_build_object('temperatura_min', v_c.t_min, 'temperatura_max', v_c.t_max,
                 'humedad_min', v_c.hr_min, 'humedad_max', v_c.hr_max, 'co2_max', v_c.co2_max),
    'recintos', coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id_recinto', id_recinto, 'recinto', recinto, 'planta', planta, 'nivel', nivel,
        'temperatura', case when hay_t then pg_catalog.jsonb_build_object(
            'valor', round(t::numeric, 1), 'ultima_lectura', t_fecha,
            'estado', public.estado_temperatura(round(t::numeric, 1), v_temporada, v_eficiencia),
            'confort', public.confort_temperatura(round(t::numeric, 1), v_c.t_min, v_c.t_max)) end,
        'humedad', case when hay_h then pg_catalog.jsonb_build_object(
            'valor', round(h::numeric, 0), 'ultima_lectura', h_fecha,
            'estado', public.estado_humedad(round(h::numeric, 0)),
            'confort', public.confort_humedad(round(h::numeric, 0), v_c.hr_min, v_c.hr_max)) end,
        'co2', case when hay_c then pg_catalog.jsonb_build_object(
            'valor', round(c::numeric, 0), 'ultima_lectura', c_fecha,
            'confort', public.confort_co2(round(c::numeric, 0), v_c.co2_max)) end)
      order by nivel, recinto), '[]'::jsonb))
  into v_res
  from por_recinto;

  -- Volúmenes del modelo activo del edificio con el tramo de su sensor (sin datos: estado nulo)
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
           'clave', vs.clave_volumen, 'nombre', vs.nombre_volumen, 'id_sensor', vs.id_sensor,
           'id_recinto', s.id_recinto,
           'valor', round(ec.ultimo_valor::numeric, 1),
           'estado', case when ec.estado = 'COMUNICANDO'
                          then public.estado_temperatura(round(ec.ultimo_valor::numeric, 1), v_temporada, v_eficiencia) end,
           'confort', case when ec.estado = 'COMUNICANDO'
                          then public.confort_temperatura(round(ec.ultimo_valor::numeric, 1), v_c.t_min, v_c.t_max) end)
         order by vs.clave_volumen), '[]'::jsonb)
    into v_volumenes
  from public.volumenes_sensor vs
  join public.modelos_3d m on m.id = vs.id_modelo_3d and m.activo and m.tipo_modelo = 'EDIFICIO' and m.id_edificio = p_id_edificio
  join public.sensores s on s.id = vs.id_sensor and s.activo
  left join public.estado_comunicacion ec on ec.id_sensor = s.id;

  return v_res || pg_catalog.jsonb_build_object('volumenes', v_volumenes);
end;
$$;

-- 5. Informe mensual: % en confort y % eficiente por recinto (antes, «confort» era la eficiencia)
create or replace function private.calcular_informe(p_id_edificio uuid, p_tipo text, p_desde date, p_hasta date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  e public.edificios%rowtype;
  v_ini timestamptz;
  v_fin timestamptz;
  v_dias integer := p_hasta - p_desde + 1;
  v_partner jsonb;
  v_energia jsonb;
  v_diario jsonb;
  v_horario jsonb;
  v_ambiente jsonb;
  v_alarmas jsonb;
  v_comunicacion jsonb;
  v_total double precision;
  v_fuera double precision;
  v_horas_dato integer;
begin
  select * into e from public.edificios where id = p_id_edificio;
  v_ini := p_desde::timestamp at time zone e.zona_horaria;
  v_fin := (p_hasta + 1)::timestamp at time zone e.zona_horaria;

  select pg_catalog.jsonb_build_object('nombre', p.nombre, 'logo', p.logo_ruta) into v_partner
  from public.proveedores_edificios pe join public.proveedores p on p.id = pe.id_proveedor
  where pe.id_edificio = p_id_edificio and pe.activo order by pe.fecha_inicio limit 1;
  if v_partner is null then   -- el Partner del cliente
    select pg_catalog.jsonb_build_object('nombre', p.nombre, 'logo', p.logo_ruta) into v_partner
    from public.proveedores_clientes pc join public.proveedores p on p.id = pc.id_proveedor
    where pc.id_cliente = e.id_cliente and pc.activo limit 1;
  end if;

  -- Energía: el periodo, el anterior y el mismo del año pasado
  v_energia := pg_catalog.jsonb_build_object(
    'actual', private.energia_periodo(p_id_edificio, p_desde, p_hasta),
    'anterior', case when p_tipo = 'MENSUAL'
      then private.energia_periodo(p_id_edificio, (p_desde - interval '1 month')::date, p_desde - 1)
      else private.energia_periodo(p_id_edificio, p_desde - v_dias, p_desde - 1) end,
    'anio_anterior', private.energia_periodo(p_id_edificio, (p_desde - interval '1 year')::date, (p_hasta - interval '1 year')::date));

  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('fecha', g.f::date,
           'electricidad', x.electricidad, 'gas', x.gas, 'agua', x.agua, 'renovable', x.renovable) order by g.f)
    into v_diario
  from pg_catalog.generate_series(p_desde, p_hasta, interval '1 day') g(f)
  left join lateral (
    select pg_catalog.round(sum(r.valor) filter (where r.indicador = 'CONSUMO_ELECTRICIDAD')::numeric, 1) as electricidad,
           pg_catalog.round(sum(r.valor) filter (where r.indicador = 'CONSUMO_GAS')::numeric, 1) as gas,
           pg_catalog.round(sum(r.valor) filter (where r.indicador = 'CONSUMO_AGUA')::numeric, 2) as agua,
           pg_catalog.round(sum(r.valor) filter (where r.indicador like 'GENERACION_%')::numeric, 1) as renovable
    from public.resumenes_diarios r where r.id_edificio = p_id_edificio and r.fecha = g.f::date
  ) x on true;

  -- Dentro y fuera del horario de uso (calendario del edificio)
  begin
    select sum(valor) into v_total from public.serie_energia(p_id_edificio, 'ENERGIA_CONSUMIDA', v_ini, v_fin, 'dia', 'TODOS');
    select sum(valor) into v_fuera from public.serie_energia(p_id_edificio, 'ENERGIA_CONSUMIDA', v_ini, v_fin, 'dia', 'FUERA_HORARIO');
    -- Con datos diarios (históricos importados) no se puede separar el horario de uso
    select count(*) filter (where valor is not null and valor <> 0) into v_horas_dato
    from public.serie_energia(p_id_edificio, 'ENERGIA_CONSUMIDA', v_ini, v_fin, 'hora', 'TODOS');
    if coalesce(v_total, 0) > 0 and v_horas_dato < v_dias * 12 then
      v_horario := pg_catalog.jsonb_build_object('total_kwh', pg_catalog.round(v_total::numeric, 1), 'sin_detalle', true);
    elsif coalesce(v_total, 0) > 0 then
      v_horario := pg_catalog.jsonb_build_object('total_kwh', pg_catalog.round(v_total::numeric, 1),
        'fuera_kwh', pg_catalog.round(coalesce(v_fuera, 0)::numeric, 1),
        'fuera_pct', pg_catalog.round((coalesce(v_fuera, 0) / v_total * 100)::numeric, 1));
    end if;
  exception when others then
    v_horario := null;
  end;

  -- Ambiente (solo el mensual): horas de uso, temperatura respecto a la eficiente y CO₂, por recinto
  if p_tipo = 'MENSUAL' then
    with horas as (
      select h, (h at time zone e.zona_horaria)::date as dia
      from pg_catalog.generate_series(v_ini, v_fin - interval '1 hour', interval '1 hour') h
      where private.en_horario(p_id_edificio, h)
    ),
    temporada as (
      select x.dia, x.t, case x.t when 'INVIERNO' then e.temp_eficiencia_invierno when 'VERANO' then e.temp_eficiencia_verano end as te,
             rc.t_min, rc.t_max, rc.co2_max
      from (select distinct dia, public.temporada_edificio(p_id_edificio, dia) as t from horas) x
      cross join lateral private.rangos_confort(p_id_edificio, x.t) rc
    ),
    sens as (
      select s.id, f.codigo as familia, rc.id as id_recinto, rc.nombre as recinto, pl.nombre as planta, pl.nivel
      from public.sensores s
      join public.familias_sensor f on f.id = s.id_familia and f.codigo in ('TEMPERATURA', 'CO2')
      join public.recintos rc on rc.id = s.id_recinto and coalesce(rc.tipo, '') <> 'ZONA_EXTERIOR'
      join public.plantas pl on pl.id = rc.id_planta and pl.id_edificio = p_id_edificio
      where s.activo and s.id_parametro_medidor is null
    ),
    horarias as (
      select se.id_recinto, se.familia, h.h, h.dia, avg(l.valor) as v
      from sens se
      join public.lecturas l on l.id_sensor = se.id and l.fecha_hora >= v_ini and l.fecha_hora < v_fin
      join horas h on h.h = pg_catalog.date_trunc('hour', l.fecha_hora)
      group by 1, 2, 3, 4
    ),
    por_recinto as (
      select r.id_recinto, r.recinto, r.planta, r.nivel,
        count(*) filter (where ho.familia = 'TEMPERATURA') as horas_temp,
        count(*) filter (where ho.familia = 'TEMPERATURA' and public.estado_temperatura(ho.v::numeric, t.t, t.te) in ('EFICIENTE', 'LEVE')) as horas_ok,
        count(*) filter (where ho.familia = 'TEMPERATURA' and t.t in ('INVIERNO', 'VERANO')) as horas_temporada,
        count(*) filter (where ho.familia = 'TEMPERATURA' and public.confort_temperatura(ho.v::numeric, t.t_min, t.t_max) = 'CONFORT') as horas_confort,
        count(*) filter (where ho.familia = 'TEMPERATURA' and public.confort_temperatura(ho.v::numeric, t.t_min, t.t_max) in ('FRIO', 'MUY_FRIO')) as horas_frio,
        count(*) filter (where ho.familia = 'TEMPERATURA' and public.confort_temperatura(ho.v::numeric, t.t_min, t.t_max) in ('CALOR', 'MUY_CALOR')) as horas_calor,
        count(*) filter (where ho.familia = 'TEMPERATURA' and public.estado_temperatura(ho.v::numeric, t.t, t.te) in ('ALTO', 'MUY_ALTO')) as horas_alto,
        avg(ho.v) filter (where ho.familia = 'TEMPERATURA') as temp_media,
        avg(ho.v) filter (where ho.familia = 'CO2') as co2_medio,
        max(ho.v) filter (where ho.familia = 'CO2') as co2_max,
        count(*) filter (where ho.familia = 'CO2' and ho.v > t.co2_max) as horas_co2_alto
      from (select distinct id_recinto, recinto, planta, nivel from sens) r
      left join horarias ho on ho.id_recinto = r.id_recinto
      left join temporada t on t.dia = ho.dia
      group by 1, 2, 3, 4
    )
    select pg_catalog.jsonb_build_object(
      'horas_uso', (select count(*) from horas),
      'criterios', 2,   -- D70: pct_confort es confort y pct_eficiente, eficiencia (antes, pct_confort era la eficiencia)
      'confort_invierno', (select pg_catalog.jsonb_build_object('min', t_min, 'max', t_max) from private.rangos_confort(p_id_edificio, 'INVIERNO')),
      'confort_verano', (select pg_catalog.jsonb_build_object('min', t_min, 'max', t_max) from private.rangos_confort(p_id_edificio, 'VERANO')),
      'co2_max', (select co2_max from private.rangos_confort(p_id_edificio, 'INVIERNO')),
      'recintos', coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'recinto', recinto, 'planta', planta,
        'temp_media', pg_catalog.round(temp_media::numeric, 1),
        -- D70: confort (rango de confort de la temporada) y eficiencia (eficiente o desvío leve; solo invierno y verano)
        'pct_confort', case when horas_temp > 0 then pg_catalog.round((horas_confort::numeric / horas_temp * 100), 0) end,
        'horas_frio', horas_frio, 'horas_calor', horas_calor,
        'pct_eficiente', case when horas_temporada > 0 then pg_catalog.round((horas_ok::numeric / horas_temporada * 100), 0) end,
        'horas_alto', horas_alto,
        'co2_medio', pg_catalog.round(co2_medio::numeric, 0), 'co2_max', pg_catalog.round(co2_max::numeric, 0),
        'horas_co2_alto', horas_co2_alto) order by nivel, recinto), '[]'::jsonb))
    into v_ambiente
    from por_recinto where horas_temp > 0 or co2_medio is not null;
  end if;

  -- Alarmas del periodo
  with ev as (
    select ea.*, n.codigo as nivel, ra.nombre as regla,
           extract(epoch from ea.fecha_reconocimiento - ea.fecha_inicio) / 60 as min_rec,
           extract(epoch from coalesce(ea.fecha_resuelta, ea.fecha_cierre) - ea.fecha_inicio) / 60 as min_res
    from public.eventos_alarma ea
    join public.reglas_alarma ra on ra.id = ea.id_regla_alarma and ra.id_edificio = p_id_edificio
    join public.niveles_alarma n on n.id = ra.id_nivel_alarma
    where ea.fecha_inicio >= v_ini and ea.fecha_inicio < v_fin
  ),
  ic as (
    select ic.*, s.nombre as sensor, r.nombre as recinto
    from public.incidencias_comunicacion ic
    join public.sensores s on s.id = ic.id_sensor
    join public.recintos r on r.id = s.id_recinto
    join public.plantas p on p.id = r.id_planta and p.id_edificio = p_id_edificio
    where ic.fecha_inicio >= v_ini and ic.fecha_inicio < v_fin
  )
  select pg_catalog.jsonb_build_object(
    'total', (select count(*) from ev),
    'muy_criticas', (select count(*) from ev where nivel = 'MUY_CRITICA'),
    'criticas', (select count(*) from ev where nivel = 'CRITICA'),
    'avisos', (select count(*) from ev where nivel = 'AVISO'),
    'sin_comunicacion', (select count(*) from ic),
    'min_reconocer_medio', (select pg_catalog.round(avg(min_rec)::numeric) from ev where min_rec is not null),
    'min_resolver_medio', (select pg_catalog.round(avg(min_res)::numeric) from ev where min_res is not null),
    'por_regla', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('regla', regla, 'nivel', nivel, 'veces', n) order by n desc, regla)
                           from (select regla, nivel, count(*) as n from ev group by 1, 2 order by 3 desc, 1 limit 8) x), '[]'::jsonb),
    'lista_muy_criticas', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'regla', ev.regla, 'detalle', ev.mensaje, 'desde', ev.fecha_inicio, 'minutos', pg_catalog.round(ev.min_res::numeric),
        'minutos_reconocer', pg_catalog.round(ev.min_rec::numeric), 'estado', ev.estado,
        'cierra', case when ev.cierre_automatico then 'Automático' else u.nombre end, 'comentario', ev.comentario) order by ev.fecha_inicio)
      from ev left join public.usuarios u on u.id = ev.id_usuario_cierra where ev.nivel = 'MUY_CRITICA'), '[]'::jsonb),
    'lista_avisos', coalesce((select pg_catalog.jsonb_agg(x.f order by x.d desc) from (
        select ev.fecha_inicio as d, pg_catalog.jsonb_build_object('regla', ev.regla, 'detalle', ev.mensaje, 'desde', ev.fecha_inicio,
                 'minutos', pg_catalog.round(ev.min_res::numeric)) as f from ev where ev.nivel = 'AVISO'
        union all
        -- Si muchos sensores dejan de comunicar a la vez es un corte general (pasarela, red o servidor): una sola línea
        select g.desde, case when g.n >= 3
                 then pg_catalog.jsonb_build_object('regla', 'Corte de comunicación general',
                        'detalle', g.n || ' sensores a la vez (pasarela, red o servidor)', 'desde', g.desde, 'minutos', g.minutos, 'sensores', g.n)
                 else pg_catalog.jsonb_build_object('regla', 'Sin comunicación', 'detalle', g.detalle, 'desde', g.desde, 'minutos', g.minutos) end
        from (select pg_catalog.date_bin(interval '15 minutes', ic.fecha_inicio, v_ini) as tramo, min(ic.fecha_inicio) as desde, count(*) as n,
                     pg_catalog.round(max(extract(epoch from coalesce(ic.fecha_fin, v_fin) - ic.fecha_inicio)) / 60) as minutos,
                     min(ic.sensor || ' · ' || ic.recinto) as detalle
              from ic group by 1) g
        order by 1 desc limit 30) x), '[]'::jsonb),
    'cortes_generales', (select count(*) from (select 1 from ic group by pg_catalog.date_bin(interval '15 minutes', ic.fecha_inicio, v_ini)
                                               having count(*) >= 3) c),
    'abiertas_al_final', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'regla', ra.nombre, 'nivel', n.codigo, 'desde', ea.fecha_inicio, 'detalle', ea.mensaje) order by n.prioridad desc, ea.fecha_inicio)
      from public.eventos_alarma ea
      join public.reglas_alarma ra on ra.id = ea.id_regla_alarma and ra.id_edificio = p_id_edificio
      join public.niveles_alarma n on n.id = ra.id_nivel_alarma
      where ea.fecha_inicio < v_fin and (ea.fecha_cierre is null or ea.fecha_cierre >= v_fin)), '[]'::jsonb))
  into v_alarmas;

  -- Comunicación: horas con datos de cada sensor activo
  with s as (
    select s.id, s.nombre, rc.nombre as recinto,
      x.horas, x.lecturas, x.dias,
      -- Horas esperadas desde el alta del sensor o, si hay datos anteriores importados, desde el inicio del periodo
      greatest(1, extract(epoch from v_fin - greatest(v_ini, least(s.fecha_alta::timestamp at time zone e.zona_horaria, x.primera))) / 3600) as esperadas
    from public.sensores s
    join public.recintos rc on rc.id = s.id_recinto
    join public.plantas pl on pl.id = rc.id_planta and pl.id_edificio = p_id_edificio
    cross join lateral (
      select count(distinct pg_catalog.date_trunc('hour', l.fecha_hora)) as horas, min(l.fecha_hora) as primera, count(*) as lecturas,
             count(distinct (l.fecha_hora at time zone e.zona_horaria)::date) as dias
      from public.lecturas l where l.id_sensor = s.id and l.fecha_hora >= v_ini and l.fecha_hora < v_fin
    ) x
    where s.activo and (s.fecha_alta <= p_hasta or x.horas > 0)
  ),
  -- Con una lectura al día o menos (históricos importados) se cuentan días con datos, no horas
  c as (
    select nombre, recinto, lecturas <= greatest(esperadas / 24, 1) + 1 as diario,
           case when lecturas <= greatest(esperadas / 24, 1) + 1 then dias / greatest(1, pg_catalog.ceil(esperadas / 24)) else horas / esperadas end as ratio
    from s
  )
  select pg_catalog.jsonb_build_object(
    'sensores', count(*),
    'diarios', count(*) filter (where diario),
    'pct_datos', case when count(*) > 0 then pg_catalog.round(avg(least(100, ratio * 100))::numeric, 1) end,
    'con_huecos', coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('sensor', nombre, 'recinto', recinto, 'diario', diario,
        'pct', pg_catalog.round(least(100, ratio * 100)::numeric, 0)) order by ratio)
      filter (where ratio < 0.95), '[]'::jsonb))
  into v_comunicacion
  from c;

  return pg_catalog.jsonb_build_object(
    'tipo', p_tipo, 'desde', p_desde, 'hasta', p_hasta,
    'edificio', pg_catalog.jsonb_build_object('id', e.id, 'nombre', e.nombre, 'codigo', e.codigo, 'municipio', e.municipio,
                                             'zona_horaria', e.zona_horaria, 'superficie_m2', e.superficie_util_m2),
    'marca', pg_catalog.jsonb_build_object('partner', v_partner,
      'plataforma', (select valor_texto from public.parametros_saas where codigo = 'NOMBRE_PLATAFORMA' and activo limit 1)),
    'energia', v_energia, 'diario', coalesce(v_diario, '[]'::jsonb), 'horario', v_horario,
    'ambiente', v_ambiente, 'alarmas', v_alarmas, 'comunicacion', v_comunicacion);
end;
$$;

revoke all on function private.calcular_informe(uuid, text, date, date) from public, anon, authenticated;
revoke all on function public.confort_temperatura(numeric, numeric, numeric) from public, anon;
revoke all on function public.confort_humedad(numeric, numeric, numeric) from public, anon;
revoke all on function public.confort_co2(numeric, integer) from public, anon;
revoke all on function public.ambiente_edificio(uuid) from public, anon;
grant execute on function public.confort_temperatura(numeric, numeric, numeric) to authenticated, service_role;
grant execute on function public.confort_humedad(numeric, numeric, numeric) to authenticated, service_role;
grant execute on function public.confort_co2(numeric, integer) to authenticated, service_role;
grant execute on function public.ambiente_edificio(uuid) to authenticated, service_role;

commit;
