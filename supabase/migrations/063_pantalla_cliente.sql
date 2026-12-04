-- =========================================================
-- 063 · Pantalla de cliente: mapa, benchmarking, indicadores, alarmas y ficha (D65, 30/11/2026)
--
-- Funciones por ámbito (nivel CLIENTE ahora; sirven también para PARTNER y PLATAFORMA):
--   · edificios_mapa(nivel, id): cada edificio con su posición, uso, superficies, estado para el
--     mapa (OK, ALARMA, COMUNICACION, PARAMETRIZACION, SUSPENDIDO), alarmas abiertas, sensores sin
--     comunicación y energía final por m² del año móvil.
--   · indicadores_ambito(nivel, id): los indicadores normalizados (D64) del año móvil de cada edificio
--     (ranking) y del conjunto: suma de consumos entre suma de superficies, nunca media de ratios.
--     La variación frente a los 12 meses anteriores solo con los edificios que tienen datos en los
--     dos periodos (como los KPI).
--   · alarmas_ambito(nivel, id): las alarmas y avisos abiertos de todos los edificios.
--   · ficha_cliente(id): datos del cliente, su Partner y el resumen de sus edificios.
-- Benchmarking BASIC = ranking simple; el avanzado (referencias por uso) es de PRO.
-- El desglose por uso (% del consumo) ya no cuenta como 0 % los días sin datos de sus submedidores.
-- Además, las averías simuladas llevan su edificio: el simulador de la API las aplica solo al
-- edificio DEMO-* en el que se simulan (hay varios edificios simulados).
-- =========================================================
begin;

-- 1. Mapa y lista
create or replace function public.edificios_mapa(p_nivel text, p_id uuid default null)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with
  ed as (
    select e.*, c.nombre as cliente,
           (pg_catalog.now() at time zone e.zona_horaria)::date as hoy
    from public.edificios e
    join public.clientes c on c.id = e.id_cliente
    where e.id in (select public.edificios_de_ambito(p_nivel, p_id))
  ),
  al as (
    select ed.id,
           count(*) filter (where a->>'tipo' = 'ALARMA' and a->>'estado' in ('ACTIVA', 'RECONOCIDA')) as alarmas,
           count(*) filter (where a->>'tipo' = 'ALARMA' and a->>'estado' in ('ACTIVA', 'RECONOCIDA')
                            and a->>'nivel' in ('MUY_CRITICA', 'CRITICA')) as criticas,
           count(*) filter (where a->>'tipo' = 'COMUNICACION') as sin_comunicacion
    from ed cross join lateral pg_catalog.jsonb_array_elements(public.alarmas_edificio(ed.id)) a
    group by ed.id
  ),
  ind as (
    select d.id_edificio, sum(d.num) as kwh
    from public.indicadores_diarios d join ed on ed.id = d.id_edificio
    where d.indicador = 'ENERGIA_FINAL_M2' and d.fecha > ed.hoy - 365 and d.fecha <= ed.hoy
    group by d.id_edificio
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', ed.id, 'codigo', ed.codigo, 'nombre', ed.nombre, 'cliente', ed.cliente, 'id_cliente', ed.id_cliente,
      'direccion', ed.direccion, 'municipio', ed.municipio, 'provincia', ed.provincia,
      'latitud', ed.latitud, 'longitud', ed.longitud, 'uso', ed.uso_edificio,
      'superficie_construida', ed.superficie_construida_m2, 'superficie_climatizada', ed.superficie_climatizada_m2,
      'estado', ed.estado,
      'estado_mapa', case when ed.estado = 'SUSPENDIDO' then 'SUSPENDIDO'
                          when ed.estado = 'PENDIENTE_PARAMETRIZACION' then 'PARAMETRIZACION'
                          when coalesce(al.alarmas, 0) > 0 then 'ALARMA'
                          when coalesce(al.sin_comunicacion, 0) > 0 then 'COMUNICACION'
                          else 'OK' end,
      'alarmas', coalesce(al.alarmas, 0), 'alarmas_criticas', coalesce(al.criticas, 0),
      'sin_comunicacion', coalesce(al.sin_comunicacion, 0),
      'kwh_m2', case when ed.superficie_climatizada_m2 > 0 then ind.kwh / ed.superficie_climatizada_m2 end)
    order by ed.nombre), '[]'::jsonb)
  from ed left join al on al.id = ed.id left join ind on ind.id_edificio = ed.id;
$$;

-- 2. Indicadores del ámbito (año móvil) y de cada edificio (ranking)
create or replace function private.indicador_por_m2(p_id text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_id in ('ENERGIA_FINAL_M2', 'PRIMARIA_TOTAL_M2', 'PRIMARIA_NREN_M2', 'CARBONO_M2', 'AGUA_M2',
                  'CALEFACCION_GD', 'REFRIGERACION_GD');
$$;

create or replace function public.indicadores_ambito(p_nivel text, p_id uuid default null)
returns jsonb
language plpgsql
stable
security definer   -- lee el catálogo privado de cada edificio; el acceso, por edificios_de_ambito y VER_LECTURAS
set search_path = ''
as $$
declare
  v jsonb;
begin
  if not (private.sin_usuario_plataforma() or private.usuario_tiene_permiso('VER_LECTURAS')) then
    raise exception 'Sin permiso para ver los indicadores';
  end if;
  with
  ed as (
    select e.id, e.nombre, e.codigo, e.uso_edificio, e.superficie_climatizada_m2 as sup,
           (pg_catalog.now() at time zone e.zona_horaria)::date as hoy
    from public.edificios e
    where e.id in (select public.edificios_de_ambito(p_nivel, p_id))
  ),
  cat as (
    select ed.id as id_edificio, c.*
    from ed cross join lateral private.catalogo_indicadores(ed.id) c
  ),
  agg as (
    -- Por edificio e indicador: los 365 días hasta hoy (1) y los 365 anteriores (0)
    select d.id_edificio, d.indicador,
           sum(d.num) filter (where d.fecha > ed.hoy - 365) as n1, sum(d.den) filter (where d.fecha > ed.hoy - 365) as d1,
           sum(d.num) filter (where d.fecha <= ed.hoy - 365) as n0, sum(d.den) filter (where d.fecha <= ed.hoy - 365) as d0,
           count(*) filter (where d.fecha > ed.hoy - 365 and d.muestras > 0) as dias1,
           count(*) filter (where d.fecha <= ed.hoy - 365 and d.muestras > 0) as dias0
    from public.indicadores_diarios d join ed on ed.id = d.id_edificio
    where d.fecha > ed.hoy - 730 and d.fecha <= ed.hoy
    group by 1, 2
  ),
  por_edificio as (
    select c.id_edificio, c.id, c.nombre, c.unidad, c.norma, c.orden, c.disponible, c.motivo, ed.sup, ed.nombre as edificio,
           ed.uso_edificio, a.n1, a.d1, a.n0, a.d0, a.dias1,
           c.disponible and a.dias1 > 0 and a.dias0 >= 0.9 * a.dias1 as comparable,
           case when c.disponible then private.valor_indicador(c.id, a.n1, a.d1, ed.sup) end as valor
    from cat c join ed on ed.id = c.id_edificio
    left join agg a on a.id_edificio = c.id_edificio and a.indicador = c.id
  ),
  -- Conjunto: suma de numeradores entre suma de denominadores (con la superficie de cada edificio)
  conjunto as (
    select p.id, min(p.nombre) as nombre, min(p.unidad) as unidad, min(p.norma) as norma, min(p.orden) as orden,
           bool_or(p.disponible) as disponible,
           case when private.indicador_por_m2(p.id) and bool_or(p.d1 is not null) then
                  private.valor_indicador(p.id, sum(p.n1) filter (where p.disponible), sum(p.d1 * p.sup) filter (where p.disponible), 1)
                when private.indicador_por_m2(p.id) then
                  private.valor_indicador(p.id, sum(p.n1) filter (where p.disponible and p.n1 is not null), null,
                                          sum(p.sup) filter (where p.disponible and p.n1 is not null))
                else private.valor_indicador(p.id, sum(p.n1) filter (where p.disponible), sum(p.d1) filter (where p.disponible), 1)
           end as total,
           -- Variación: solo los edificios con datos en los dos periodos
           case when private.indicador_por_m2(p.id) and bool_or(p.d1 is not null) then
                  private.valor_indicador(p.id, sum(p.n1) filter (where p.comparable), sum(p.d1 * p.sup) filter (where p.comparable), 1)
                when private.indicador_por_m2(p.id) then
                  private.valor_indicador(p.id, sum(p.n1) filter (where p.comparable), null, sum(p.sup) filter (where p.comparable))
                else private.valor_indicador(p.id, sum(p.n1) filter (where p.comparable), sum(p.d1) filter (where p.comparable), 1)
           end as act_cmp,
           case when private.indicador_por_m2(p.id) and bool_or(p.d0 is not null) then
                  private.valor_indicador(p.id, sum(p.n0) filter (where p.comparable), sum(p.d0 * p.sup) filter (where p.comparable), 1)
                when private.indicador_por_m2(p.id) then
                  private.valor_indicador(p.id, sum(p.n0) filter (where p.comparable), null, sum(p.sup) filter (where p.comparable))
                else private.valor_indicador(p.id, sum(p.n0) filter (where p.comparable), sum(p.d0) filter (where p.comparable), 1)
           end as prev_cmp,
           count(*) filter (where p.comparable) as comparables,
           count(*) filter (where p.valor is not null) as con_valor,
           pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
             'id', p.id_edificio, 'nombre', p.edificio, 'uso', p.uso_edificio, 'valor', p.valor, 'dias', p.dias1,
             'motivo', case when not p.disponible then p.motivo end) order by p.valor desc nulls last) as edificios
    from por_edificio p
    group by p.id
  )
  select pg_catalog.jsonb_build_object(
    'desde', (select min(hoy) from ed) - 364, 'hasta', (select max(hoy) from ed),
    'edificios', (select count(*) from ed),
    'superficie_climatizada', (select sum(sup) from ed),
    'indicadores', coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id', c.id, 'nombre', c.nombre, 'unidad', c.unidad, 'norma', c.norma, 'disponible', c.disponible,
        'valor', c.total, 'comparables', c.comparables, 'con_valor', c.con_valor,
        'variacion', case when c.prev_cmp is not null and c.prev_cmp <> 0 and c.act_cmp is not null
                          then (c.act_cmp - c.prev_cmp) / abs(c.prev_cmp) * 100 end,
        'edificios', c.edificios) order by c.orden, c.nombre), '[]'::jsonb))
  into v
  from conjunto c;
  return v;
end;
$$;

-- 3. Alarmas abiertas de todos los edificios del ámbito
create or replace function public.alarmas_ambito(p_nivel text, p_id uuid default null)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select coalesce(pg_catalog.jsonb_agg(a || pg_catalog.jsonb_build_object('id_edificio', e.id, 'edificio', e.nombre, 'codigo_edificio', e.codigo)
                                       order by case a->>'estado' when 'ACTIVA' then 0 when 'RECONOCIDA' then 1 else 2 end,
                                                (a->>'prioridad')::integer desc nulls last, a->>'desde' desc), '[]'::jsonb)
  from public.edificios e
  cross join lateral pg_catalog.jsonb_array_elements(public.alarmas_edificio(e.id)) a
  where e.id in (select public.edificios_de_ambito(p_nivel, p_id));
$$;

-- 4. Ficha del cliente
create or replace function public.ficha_cliente(p_id_cliente uuid)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'id', c.id, 'codigo', c.codigo, 'nombre', c.nombre, 'cif', c.cif, 'email', c.email, 'telefono', c.telefono,
    'descripcion', c.descripcion, 'estado', c.estado, 'fecha_alta', c.fecha_alta,
    'partner', (select p.nombre from public.proveedores_clientes pc join public.proveedores p on p.id = pc.id_proveedor
                where pc.id_cliente = c.id and pc.activo limit 1),
    'edificios', (select count(*) from public.edificios e where e.id_cliente = c.id and e.activo),
    'superficie_construida', (select sum(e.superficie_construida_m2) from public.edificios e where e.id_cliente = c.id and e.activo),
    'superficie_util', (select sum(e.superficie_util_m2) from public.edificios e where e.id_cliente = c.id and e.activo),
    'superficie_climatizada', (select sum(e.superficie_climatizada_m2) from public.edificios e where e.id_cliente = c.id and e.activo),
    'usos', (select pg_catalog.jsonb_agg(distinct e.uso_edificio) from public.edificios e
             where e.id_cliente = c.id and e.activo and e.uso_edificio is not null),
    'municipios', (select pg_catalog.jsonb_agg(distinct e.municipio) from public.edificios e
                   where e.id_cliente = c.id and e.activo and e.municipio is not null))
  from public.clientes c
  where c.id = p_id_cliente;
$$;

-- 5. Averías simuladas con su edificio (054): el simulador las aplica solo a ese edificio
drop function if exists public.averias_simuladas_activas();
create function public.averias_simuladas_activas()
returns table (tipo text, valor numeric, inicio timestamptz, fin timestamptz, edificio text)
language sql
stable
security definer
set search_path = ''
as $$
  select a.tipo, a.valor, a.inicio, a.fin, e.codigo::text
  from public.averias_simuladas a join public.edificios e on e.id = a.id_edificio and e.codigo like 'DEMO-%'
  where a.fin > pg_catalog.now() - interval '2 days'
  order by a.inicio;
$$;

-- 6. Desglose por uso (061): los días sin datos de los submedidores del uso no cuentan
-- Partes de los indicadores por intervalo: valor = num / den (den nulo = 1), dividido por la
-- superficie climatizada si es por m² y multiplicado por la escala (100 en %, 1000 en Wh).
-- num y den se suman entre intervalos, así el valor de un periodo largo (año móvil) es
-- la suma de las partes y no la media de los valores. Varios indicadores de una vez: cada
-- familia (energía, usos, agua, datos, climatización) lee sus datos una sola vez.
create or replace function private.partes_indicadores(
  p_id_edificio uuid, p_indicadores text[], p_desde timestamptz, p_hasta timestamptz, p_granularidad text)
returns table (indicador text, instante timestamptz, num double precision, den double precision, muestras integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_z text;
  v_me uuid;
  v_dia_desde date;
  v_dia_hasta date;
  v_uso text;
  v_energia constant text[] := array['ENERGIA_FINAL_M2', 'PRIMARIA_TOTAL_M2', 'PRIMARIA_NREN_M2', 'CARBONO_M2', 'RER'];
  v_clima constant text[] := array['CALOR_UTIL', 'FRIO_UTIL', 'CALEFACCION_GD', 'REFRIGERACION_GD'];
begin
  select zona_horaria into v_z from public.edificios where id = p_id_edificio;
  v_dia_desde := (p_desde at time zone v_z)::date;
  v_dia_hasta := ((p_hasta - interval '1 microsecond') at time zone v_z)::date;

  if p_indicadores && v_energia then
    -- Mismas definiciones que serie_energia (038): consumida = red + renovable consumida + gas + térmica;
    -- emisiones solo de la red y el gas. Factores del día local de cada cuarto de hora.
    return query
    with
    mags as (
      select me.id, m.codigo from public.magnitudes_edificio me join public.magnitudes m on m.id = me.id_magnitud
      where me.id_edificio = p_id_edificio and me.ambito = 'EDIFICIO' and me.activa
        and (m.codigo in ('CONSUMO_ELECTRICIDAD', 'CONSUMO_GAS', 'ENERGIA_EXPORTADA') or m.codigo like 'GENERACION\_%')
    ),
    base as (
      select v.fecha_hora as t,
        coalesce(sum(v.valor) filter (where m.codigo = 'CONSUMO_ELECTRICIDAD'), 0) as red,
        coalesce(sum(v.valor) filter (where m.codigo in ('GENERACION_FOTOVOLTAICA', 'GENERACION_EOLICA')), 0) as gen_e,
        coalesce(sum(v.valor) filter (where m.codigo = 'ENERGIA_EXPORTADA'), 0) as exp,
        coalesce(sum(v.valor) filter (where m.codigo = 'CONSUMO_GAS'), 0) as gas,
        coalesce(sum(v.valor) filter (where m.codigo in ('GENERACION_SOLAR_TERMICA', 'GENERACION_GEOTERMIA')), 0) as term,
        coalesce(sum(v.valor) filter (where m.codigo = 'GENERACION_BIOMASA'), 0) as bio
      from public.valores_magnitud v join mags m on m.id = v.id_magnitud_edificio
      where v.fecha_hora >= p_desde and v.fecha_hora < p_hasta
      group by v.fecha_hora
    ),
    f as (
      select d::date as fecha,
        coalesce(private.parametro_vigente('FACTOR_CO2_ELECTRICIDAD', d::date), 0)::double precision as co2_e,
        coalesce(private.parametro_vigente('FACTOR_CO2_GAS', d::date), 0)::double precision as co2_g,
        coalesce(private.parametro_vigente('FP_TOTAL_ELECTRICIDAD', d::date), 0)::double precision as ft_e,
        coalesce(private.parametro_vigente('FP_NREN_ELECTRICIDAD', d::date), 0)::double precision as fn_e,
        coalesce(private.parametro_vigente('FP_TOTAL_GAS', d::date), 0)::double precision as ft_g,
        coalesce(private.parametro_vigente('FP_NREN_GAS', d::date), 0)::double precision as fn_g,
        coalesce(private.parametro_vigente('FP_TOTAL_BIOMASA', d::date), 0)::double precision as ft_b,
        coalesce(private.parametro_vigente('FP_NREN_BIOMASA', d::date), 0)::double precision as fn_b
      from pg_catalog.generate_series(v_dia_desde, v_dia_hasta, interval '1 day') d
    ),
    c as (
      select b.t, b.red, b.gas, b.bio, b.gen_e - least(b.exp, b.gen_e) as ren_e, b.term, f.*
      from base b join f on f.fecha = (b.t at time zone v_z)::date
    ),
    v as (
      select private.inicio_intervalo(c.t, p_granularidad, v_z) as i,
             sum(c.red + c.ren_e + c.gas + c.term + c.bio) as consumida,
             sum(c.red * c.co2_e + c.gas * c.co2_g) as co2,
             sum(c.red * c.ft_e + c.gas * c.ft_g + c.ren_e + c.term + c.bio * c.ft_b) as ep_tot,
             sum(c.red * c.fn_e + c.gas * c.fn_g + c.bio * c.fn_b) as ep_nren,
             count(*)::integer as n
      from c group by 1
    )
    select ind, v.i,
           case ind when 'ENERGIA_FINAL_M2' then v.consumida when 'PRIMARIA_TOTAL_M2' then v.ep_tot
                    when 'PRIMARIA_NREN_M2' then v.ep_nren when 'CARBONO_M2' then v.co2 else v.ep_tot - v.ep_nren end,
           case when ind = 'RER' then v.ep_tot end,
           v.n
    from v cross join pg_catalog.unnest(p_indicadores) ind
    where ind = any (v_energia);
  end if;

  -- Desglose por uso significativo: el grupo sobre el consumo total
  if exists (select 1 from pg_catalog.unnest(p_indicadores) x where x like 'USO\_PCT:%') then
    for v_uso in select x from pg_catalog.unnest(p_indicadores) x where x like 'USO\_PCT:%' loop
      return query
      -- Solo los intervalos con datos de los submedidores del grupo (o con reparto por porcentaje): los días
      -- sin lecturas de sus submedidores no cuentan como 0 % (063)
      with con_datos as (
        select distinct private.inicio_intervalo(vu.fecha_hora, p_granularidad, v_z) as i
        from public.valores_usos vu
        join public.usos_energia u on u.id = vu.id_uso_energia
        left join public.usos_energia pu on pu.id = u.id_padre
        where vu.id_edificio = p_id_edificio and vu.fecha_hora >= p_desde and vu.fecha_hora < p_hasta
          and coalesce(pu.codigo, u.codigo) = pg_catalog.substr(v_uso, 9)
      ),
      reparto as (
        select exists (select 1 from public.repartos_uso_edificio ru
                       join public.usos_energia u on u.id = ru.id_uso_energia
                       left join public.usos_energia pu on pu.id = u.id_padre
                       where ru.id_edificio = p_id_edificio and ru.porcentaje > 0
                         and coalesce(pu.codigo, u.codigo) = pg_catalog.substr(v_uso, 9)) as hay
      )
      select v_uso, t.instante, coalesce(u.valor, 0), t.valor, t.muestras
      from public.serie_energia(p_id_edificio, 'ENERGIA_CONSUMIDA', p_desde, p_hasta, p_granularidad) t
      left join public.serie_energia(p_id_edificio, pg_catalog.substr(v_uso, 9), p_desde, p_hasta, p_granularidad) u
        on u.instante = t.instante
      where (select hay from reparto) or t.instante in (select i from con_datos);
    end loop;
  end if;

  if p_indicadores && array['AGUA_M2', 'CAUDAL_NOCTURNO'] then
    select me.id into v_me from public.magnitudes_edificio me join public.magnitudes m on m.id = me.id_magnitud
    where me.id_edificio = p_id_edificio and me.ambito = 'EDIFICIO' and me.activa and m.codigo = 'CONSUMO_AGUA'
    limit 1;
    if 'AGUA_M2' = any (p_indicadores) then
      return query
      select 'AGUA_M2'::text, private.inicio_intervalo(v.fecha_hora, p_granularidad, v_z), sum(v.valor), null::double precision, count(*)::integer
      from public.valores_magnitud v
      where v.id_magnitud_edificio = v_me and v.fecha_hora >= p_desde and v.fecha_hora < p_hasta
      group by 2;
    end if;
    if 'CAUDAL_NOCTURNO' = any (p_indicadores) then
      -- Mínimo de los cuartos de hora entre las 2 y las 5 (hora local), en l/h; hacen falta 10 de los 12.
      -- En semanas, meses o años: la media de los mínimos diarios.
      return query
      with d as (
        select (v.fecha_hora at time zone v_z)::date as fecha, min(v.valor) * 4000 as lh, count(*) as n
        from public.valores_magnitud v
        where v.id_magnitud_edificio = v_me and v.fecha_hora >= p_desde and v.fecha_hora < p_hasta
          and (v.fecha_hora at time zone v_z)::time >= time '02:00' and (v.fecha_hora at time zone v_z)::time < time '05:00'
        group by 1
      )
      select 'CAUDAL_NOCTURNO'::text, private.inicio_intervalo(d.fecha::timestamp at time zone v_z, p_granularidad, v_z),
             sum(d.lh), count(*)::double precision, count(*)::integer
      from d where d.n >= 10 group by 2;
    end if;
  end if;

  if p_indicadores && array['DATOS_DISPONIBILIDAD', 'DATOS_CALIDAD'] then
    -- Por sensor activo y día: horas con lecturas / 24 (con 2 lecturas al día o menos, históricos
    -- diarios: 1 si hay dato), desde el alta del sensor. Calidad: lecturas válidas / lecturas.
    return query
    with
    sens as (
      select s.id, (s.fecha_alta at time zone v_z)::date as alta
      from public.sensores s
      join public.recintos r on r.id = s.id_recinto
      join public.plantas pl on pl.id = r.id_planta and pl.id_edificio = p_id_edificio
      where s.activo and s.direccion <> '{}'::jsonb
    ),
    l as (
      select x.id_sensor, (x.fecha_hora at time zone v_z)::date as fecha, count(*) as n,
             count(distinct pg_catalog.date_trunc('hour', x.fecha_hora)) as horas, count(*) filter (where x.calidad = 0) as validas
      from public.lecturas x
      where x.id_sensor in (select id from sens) and x.fecha_hora >= p_desde and x.fecha_hora < p_hasta
      group by 1, 2
    ),
    dias as (
      select d::date as fecha from pg_catalog.generate_series(v_dia_desde, least(v_dia_hasta, (pg_catalog.now() at time zone v_z)::date), interval '1 day') d
    ),
    sd as (
      select private.inicio_intervalo(dd.fecha::timestamp at time zone v_z, p_granularidad, v_z) as i,
             sum(case when coalesce(l.n, 0) = 0 then 0 when l.n <= 2 then 1 else least(1, l.horas / 24.0) end) as disp,
             count(*)::double precision as sensores_dia,
             sum(coalesce(l.validas, 0))::double precision as validas, sum(coalesce(l.n, 0))::double precision as lecturas,
             count(*)::integer as n
      from dias dd join sens s on s.alta <= dd.fecha
      left join l on l.id_sensor = s.id and l.fecha = dd.fecha
      group by 1
    )
    select ind, sd.i,
           case ind when 'DATOS_DISPONIBILIDAD' then sd.disp else sd.validas end,
           case ind when 'DATOS_DISPONIBILIDAD' then sd.sensores_dia else sd.lecturas end,
           sd.n
    from sd cross join pg_catalog.unnest(p_indicadores) ind
    where ind in ('DATOS_DISPONIBILIDAD', 'DATOS_CALIDAD');
  end if;

  if p_indicadores && v_clima then
    -- Calor y frío útiles; consumo (energía final del submedidor) de los días con temperatura
    -- exterior / grados-día de esos días
    return query
    with
    c as materialized (select * from private.consumo_climatizacion(p_id_edificio, p_desde, p_hasta)),
    t as (select * from private.temperatura_exterior_diaria(p_id_edificio, v_dia_desde, v_dia_hasta) x where x.tmedia is not null),
    gd as (
      select t.fecha,
             case when t.tmedia <= coalesce(private.parametro_vigente('GD_CALEFACCION_UMBRAL', t.fecha), 15)
                  then coalesce(private.parametro_vigente('GD_CALEFACCION_BASE', t.fecha), 18) - t.tmedia else 0 end::double precision as gdc,
             case when t.tmedia >= coalesce(private.parametro_vigente('GD_REFRIGERACION_UMBRAL', t.fecha), 24)
                  then t.tmedia - coalesce(private.parametro_vigente('GD_REFRIGERACION_BASE', t.fecha), 21) else 0 end::double precision as gdr
      from t
    ),
    k as (
      select c.fecha, sum(c.kwh) filter (where c.servicio = 'CALOR') as calor, sum(c.kwh) filter (where c.servicio = 'FRIO') as frio
      from c group by 1
    )
    select x.ind, private.inicio_intervalo(c.instante, p_granularidad, v_z), sum(c.util), null::double precision, count(*)::integer
    from c join (values ('CALOR_UTIL', 'CALOR'), ('FRIO_UTIL', 'FRIO')) x(ind, srv) on x.srv = c.servicio
    where x.ind = any (p_indicadores)
    group by 1, 2
    union all
    select x.ind, private.inicio_intervalo(gd.fecha::timestamp at time zone v_z, p_granularidad, v_z),
           sum(coalesce(case x.ind when 'CALEFACCION_GD' then k.calor else k.frio end, 0)),
           sum(case x.ind when 'CALEFACCION_GD' then gd.gdc else gd.gdr end), count(*)::integer
    from gd join k on k.fecha = gd.fecha   -- solo los días con consumo medido
    cross join (values ('CALEFACCION_GD'), ('REFRIGERACION_GD')) x(ind)
    where x.ind = any (p_indicadores)
    group by 1, 2;
  end if;
end;
$$;

-- Se recalculan esos indicadores (cola de 062)
insert into public.indicadores_pendientes (id_edificio, fecha)
select distinct d.id_edificio, d.fecha from public.indicadores_diarios d where d.indicador like 'USO\_PCT:%'
on conflict do nothing;

-- 7. Permisos
revoke all on function public.edificios_mapa(text, uuid) from public, anon;
revoke all on function private.indicador_por_m2(text) from public, anon;
revoke all on function public.indicadores_ambito(text, uuid) from public, anon;
revoke all on function public.alarmas_ambito(text, uuid) from public, anon;
revoke all on function public.ficha_cliente(uuid) from public, anon;
revoke all on function public.averias_simuladas_activas() from public, anon, authenticated;
grant execute on function public.edificios_mapa(text, uuid) to authenticated, service_role;
grant execute on function private.indicador_por_m2(text) to authenticated, service_role;
grant execute on function public.indicadores_ambito(text, uuid) to authenticated, service_role;
grant execute on function public.alarmas_ambito(text, uuid) to authenticated, service_role;
grant execute on function public.ficha_cliente(uuid) to authenticated, service_role;
grant execute on function public.averias_simuladas_activas() to service_role;

commit;
