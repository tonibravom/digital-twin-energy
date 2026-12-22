-- =========================================================
-- 066 · Informes del cliente (D68, 22/12/2026)
--
-- Lo mismo que el informe del edificio (056-058), acumulando los datos de varios edificios del cliente.
--  · Automáticos: el lunes el semanal y el día 1 el mensual, con TODOS los edificios activos del cliente,
--    y su email a los destinatarios que elige el Partner (como en el edificio).
--  · A demanda («personalizado»): los usuarios del cliente y del Partner eligen los edificios (en la web
--    vienen marcados los que deja la búsqueda) y el periodo (hasta un año).
-- Cada informe es una foto guardada en `informes_cliente.datos`, con la lista de edificios incluidos: si
-- después se añade o se quita un edificio, el informe no cambia. Solo lo ve quien tiene acceso al cliente
-- y a TODOS los edificios que incluye.
-- Sale de lo que ya está calculado (resumenes_diarios, indicadores_diarios, alarmas y, para el consumo
-- fuera de horario, los informes de cada edificio del mismo periodo): no recorre lecturas.
-- Sin anexo de una página por edificio: una tabla comparativa por edificio (D68).
-- =========================================================
begin;

-- 1. Tablas
create table if not exists public.informes_cliente (
  id uuid primary key default gen_random_uuid(),
  id_cliente uuid not null references public.clientes(id),
  tipo text not null check (tipo in ('SEMANAL', 'MENSUAL', 'PERSONALIZADO')),
  desde date not null,
  hasta date not null,
  edificios uuid[] not null,
  titulo text,
  datos jsonb not null,
  generado_en timestamptz not null default pg_catalog.now(),
  generado_por uuid references public.usuarios(id),
  activo boolean not null default true,
  created_at timestamptz not null default pg_catalog.now(),
  constraint ck_informes_cliente_periodo check (hasta >= desde and hasta - desde <= 366),
  constraint ck_informes_cliente_edificios check (pg_catalog.cardinality(edificios) > 0)
);
create unique index if not exists ux_informes_cliente_periodo on public.informes_cliente (id_cliente, tipo, desde)
  where tipo <> 'PERSONALIZADO';
create index if not exists ix_informes_cliente_cliente on public.informes_cliente (id_cliente, desde desc);
alter table public.informes_cliente enable row level security;
comment on table public.informes_cliente is
  'Informes de varios edificios de un cliente (D68): foto guardada en datos; edificios = los incluidos.';

-- Lo ve quien tiene acceso al cliente y a todos sus edificios incluidos
drop policy if exists informes_cliente_select on public.informes_cliente;
create policy informes_cliente_select on public.informes_cliente for select to authenticated
using (activo
       and private.usuario_tiene_acceso_cliente(id_cliente)
       and (select private.usuario_tiene_permiso('VER_EDIFICIO'))
       and edificios <@ (select coalesce(pg_catalog.array_agg(x), '{}') from private.edificios_accesibles() x));
grant select on public.informes_cliente to authenticated;

create table if not exists public.informes_cliente_destinatarios (
  id_cliente uuid not null references public.clientes(id),
  id_usuario uuid not null references public.usuarios(id),
  semanal boolean not null default false,
  mensual boolean not null default false,
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  primary key (id_cliente, id_usuario)
);
alter table public.informes_cliente_destinatarios enable row level security;
drop policy if exists informes_cliente_destinatarios_select on public.informes_cliente_destinatarios;
create policy informes_cliente_destinatarios_select on public.informes_cliente_destinatarios for select to authenticated
using (private.usuario_tiene_acceso_cliente(id_cliente) and (select private.usuario_tiene_permiso('VER_EDIFICIO')));
grant select on public.informes_cliente_destinatarios to authenticated;
-- Sin políticas de escritura: todo por funciones

-- 2. Emails (notificaciones tipo INFORME, motivos del cliente)
alter table public.notificaciones drop constraint if exists ck_notificaciones_motivo;
alter table public.notificaciones add constraint ck_notificaciones_motivo check (motivo is null or motivo in
  ('INMEDIATO', 'ESCALADO', 'REAVISO', 'RESUMEN_DIARIO', 'INFORME_SEMANAL', 'INFORME_MENSUAL', 'PDS',
   'INF_CLIENTE_SEMANAL', 'INF_CLIENTE_MENSUAL'));
create unique index if not exists ux_notificaciones_informe_cliente on public.notificaciones (id_usuario, ((datos->>'id_informe_cliente')))
  where motivo in ('INF_CLIENTE_SEMANAL', 'INF_CLIENTE_MENSUAL');

-- 3. Cálculo
-- Energía de un edificio en un periodo, con el desglose de las fuentes, emisiones y evitadas (D67)
create or replace function private.energia_detalle(p_id_edificio uuid, p_desde date, p_hasta date)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with d as (
    select r.indicador, r.fecha, r.valor,
           public.factor_co2('FACTOR_CO2_ELECTRICIDAD', r.fecha) as fe, public.factor_co2('FACTOR_CO2_GAS', r.fecha) as fg
    from public.resumenes_diarios r
    where r.id_edificio = p_id_edificio and r.fecha between p_desde and p_hasta
  ),
  s as (
    select count(distinct fecha) as dias,
      coalesce(sum(valor) filter (where indicador = 'CONSUMO_ELECTRICIDAD'), 0) as electricidad,
      coalesce(sum(valor) filter (where indicador = 'CONSUMO_GAS'), 0) as gas,
      coalesce(sum(valor) filter (where indicador = 'CONSUMO_AGUA'), 0) as agua,
      coalesce(sum(valor) filter (where indicador = 'ELECTRICIDAD_EXPORTADA'), 0) as exportada,
      coalesce(sum(valor) filter (where indicador = 'GENERACION_FOTOVOLTAICA'), 0) as fotovoltaica,
      coalesce(sum(valor) filter (where indicador = 'GENERACION_EOLICA'), 0) as eolica,
      coalesce(sum(valor) filter (where indicador = 'GENERACION_SOLAR_TERMICA'), 0) as solar_termica,
      coalesce(sum(valor) filter (where indicador = 'GENERACION_GEOTERMIA'), 0) as geotermia,
      coalesce(sum(valor) filter (where indicador = 'GENERACION_BIOMASA'), 0) as biomasa,
      coalesce(sum(valor * coalesce(fe, 0)) filter (where indicador = 'CONSUMO_ELECTRICIDAD'), 0) / 1000.0 as tco2_electricidad,
      coalesce(sum(valor * coalesce(fg, 0)) filter (where indicador = 'CONSUMO_GAS'), 0) / 1000.0 as tco2_gas,
      (coalesce(sum(valor * coalesce(fe, 0)) filter (where indicador in ('GENERACION_FOTOVOLTAICA', 'GENERACION_EOLICA')), 0)
       + coalesce(sum(valor * coalesce(fg, 0)) filter (where indicador in ('GENERACION_SOLAR_TERMICA', 'GENERACION_GEOTERMIA', 'GENERACION_BIOMASA')), 0))
       / 1000.0 as tco2_evitadas
    from d
  ),
  t as (
    select s.*, greatest(s.fotovoltaica + s.eolica - s.exportada, 0) + s.solar_termica + s.geotermia + s.biomasa as renovable_consumida,
           s.fotovoltaica + s.eolica + s.solar_termica + s.geotermia + s.biomasa as renovable_generada
    from s
  )
  select case when t.dias = 0 then null else pg_catalog.jsonb_build_object(
    'dias', t.dias,
    'energia', t.electricidad + t.gas + t.renovable_consumida,
    'electricidad', t.electricidad, 'gas', t.gas, 'renovable_consumida', t.renovable_consumida,
    'agua', t.agua, 'exportada', t.exportada, 'renovable_generada', t.renovable_generada,
    'fotovoltaica', t.fotovoltaica, 'eolica', t.eolica, 'solar_termica', t.solar_termica, 'geotermia', t.geotermia, 'biomasa', t.biomasa,
    'tco2', t.tco2_electricidad + t.tco2_gas, 'tco2_electricidad', t.tco2_electricidad, 'tco2_gas', t.tco2_gas,
    'tco2_evitadas', t.tco2_evitadas) end
  from t;
$$;
revoke all on function private.energia_detalle(uuid, date, date) from public, anon, authenticated;

-- Suma de los campos numéricos de varios jsonb (los totales de energía de un conjunto de edificios)
create or replace function private.sumar_jsonb(p_lista jsonb[])
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select pg_catalog.jsonb_object_agg(k, v)
  from (select x.key as k, sum((x.value)::text::double precision) as v
        from (select j from pg_catalog.unnest(p_lista) j where pg_catalog.jsonb_typeof(j) = 'object') q,
             pg_catalog.jsonb_each(q.j) x
        where pg_catalog.jsonb_typeof(x.value) = 'number' and x.key <> 'dias'
        group by x.key) s;
$$;
revoke all on function private.sumar_jsonb(jsonb[]) from public, anon, authenticated;

create or replace function private.calcular_informe_cliente(p_id_cliente uuid, p_edificios uuid[], p_tipo text, p_desde date, p_hasta date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cli public.clientes%rowtype;
  v_dias integer := p_hasta - p_desde + 1;
  v_ant_desde date;
  v_ant_hasta date;
  v_partner jsonb;
  v_edificios jsonb;
  v_totales jsonb;
  v_diario jsonb;
  v_horario jsonb;
  v_indicadores jsonb;
  v_alarmas jsonb;
  v_datos jsonb;
  v_zona text;
begin
  select * into v_cli from public.clientes where id = p_id_cliente;
  if p_tipo = 'MENSUAL' then
    v_ant_desde := (p_desde - interval '1 month')::date; v_ant_hasta := p_desde - 1;
  else
    v_ant_desde := p_desde - v_dias; v_ant_hasta := p_desde - 1;
  end if;
  select coalesce(min(e.zona_horaria), 'Europe/Madrid') into v_zona from public.edificios e where e.id = any (p_edificios);

  select pg_catalog.jsonb_build_object('nombre', p.nombre, 'logo', p.logo_ruta) into v_partner
  from public.proveedores_clientes pc join public.proveedores p on p.id = pc.id_proveedor
  where pc.id_cliente = p_id_cliente and pc.activo order by pc.fecha_inicio limit 1;

  -- Por edificio: energía del periodo, del anterior y del mismo del año pasado; alarmas; datos; fuera de horario
  with ed as (
    select e.id, e.nombre, e.codigo, e.municipio, e.uso_edificio, e.superficie_climatizada_m2 as sup, e.zona_horaria,
           (p_desde::timestamp at time zone e.zona_horaria) as ini, ((p_hasta + 1)::timestamp at time zone e.zona_horaria) as fin
    from public.edificios e where e.id = any (p_edificios)
  ),
  ev as (
    select ra.id_edificio, n.codigo as nivel, ra.nombre as regla, ea.*,
           extract(epoch from ea.fecha_reconocimiento - ea.fecha_inicio) / 60 as min_rec,
           extract(epoch from coalesce(ea.fecha_resuelta, ea.fecha_cierre) - ea.fecha_inicio) / 60 as min_res
    from public.eventos_alarma ea
    join public.reglas_alarma ra on ra.id = ea.id_regla_alarma
    join ed on ed.id = ra.id_edificio
    join public.niveles_alarma n on n.id = ra.id_nivel_alarma
    where ea.fecha_inicio >= ed.ini and ea.fecha_inicio < ed.fin
  ),
  ic as (
    select p.id_edificio, count(*) as n
    from public.incidencias_comunicacion i
    join public.sensores s on s.id = i.id_sensor
    join public.recintos r on r.id = s.id_recinto
    join public.plantas p on p.id = r.id_planta
    join ed on ed.id = p.id_edificio
    where i.fecha_inicio >= ed.ini and i.fecha_inicio < ed.fin
    group by 1
  ),
  abiertas as (
    select ra.id_edificio, count(*) as n
    from public.eventos_alarma ea
    join public.reglas_alarma ra on ra.id = ea.id_regla_alarma
    join ed on ed.id = ra.id_edificio
    where ea.fecha_inicio < ed.fin and (ea.fecha_cierre is null or ea.fecha_cierre >= ed.fin)
    group by 1
  ),
  datos as (
    select d.id_edificio, private.valor_indicador('DATOS_DISPONIBILIDAD', sum(d.num), sum(d.den), null) as pct
    from public.indicadores_diarios d
    where d.id_edificio = any (p_edificios) and d.indicador = 'DATOS_DISPONIBILIDAD' and d.fecha between p_desde and p_hasta
    group by 1
  ),
  fila as (
    select ed.*,
           private.energia_detalle(ed.id, p_desde, p_hasta) as actual,
           private.energia_detalle(ed.id, v_ant_desde, v_ant_hasta) as anterior,
           private.energia_detalle(ed.id, (p_desde - interval '1 year')::date, (p_hasta - interval '1 year')::date) as anio_anterior,
           (select i.datos->'horario' from public.informes i
            where i.id_edificio = ed.id and i.tipo = p_tipo and i.desde = p_desde and i.hasta = p_hasta) as horario,
           (select pg_catalog.jsonb_build_object('total', count(*), 'muy_criticas', count(*) filter (where nivel = 'MUY_CRITICA'),
              'criticas', count(*) filter (where nivel = 'CRITICA'), 'avisos', count(*) filter (where nivel = 'AVISO'))
            from ev where ev.id_edificio = ed.id) as alarmas,
           coalesce((select n from ic where ic.id_edificio = ed.id), 0) as sin_comunicacion,
           coalesce((select n from abiertas a where a.id_edificio = ed.id), 0) as abiertas_al_final,
           (select pct from datos where datos.id_edificio = ed.id) as pct_datos
    from ed
  )
  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
           'id', f.id, 'nombre', f.nombre, 'codigo', f.codigo, 'municipio', f.municipio, 'uso', f.uso_edificio,
           'superficie_climatizada', f.sup, 'actual', f.actual, 'anterior', f.anterior, 'anio_anterior', f.anio_anterior,
           'kwh_m2', case when f.sup > 0 then (f.actual->>'energia')::double precision / f.sup end,
           'horario', f.horario, 'alarmas', f.alarmas, 'sin_comunicacion', f.sin_comunicacion,
           'abiertas_al_final', f.abiertas_al_final, 'pct_datos', f.pct_datos) order by f.nombre)
  into v_edificios
  from fila f;

  -- Totales del conjunto. Las comparaciones, solo con los edificios que tienen datos en los dos periodos.
  select pg_catalog.jsonb_build_object(
    'actual', private.sumar_jsonb(pg_catalog.array_agg(e->'actual')),
    'dias_con_datos', max((e->'actual'->>'dias')::integer),
    'edificios_con_datos', count(*) filter (where e->'actual' <> 'null'::jsonb),
    'anterior', pg_catalog.jsonb_build_object(
       'actual', private.sumar_jsonb(pg_catalog.array_agg(e->'actual') filter (where e->'actual' <> 'null'::jsonb and e->'anterior' <> 'null'::jsonb)),
       'valor', private.sumar_jsonb(pg_catalog.array_agg(e->'anterior') filter (where e->'actual' <> 'null'::jsonb and e->'anterior' <> 'null'::jsonb)),
       'edificios', count(*) filter (where e->'actual' <> 'null'::jsonb and e->'anterior' <> 'null'::jsonb)),
    'anio_anterior', pg_catalog.jsonb_build_object(
       'actual', private.sumar_jsonb(pg_catalog.array_agg(e->'actual') filter (where e->'actual' <> 'null'::jsonb and e->'anio_anterior' <> 'null'::jsonb)),
       'valor', private.sumar_jsonb(pg_catalog.array_agg(e->'anio_anterior') filter (where e->'actual' <> 'null'::jsonb and e->'anio_anterior' <> 'null'::jsonb)),
       'edificios', count(*) filter (where e->'actual' <> 'null'::jsonb and e->'anio_anterior' <> 'null'::jsonb)),
    'superficie_climatizada', sum((e->>'superficie_climatizada')::double precision))
  into v_totales
  from pg_catalog.jsonb_array_elements(v_edificios) e;

  -- Árboles que absorben en un año las emisiones evitadas
  v_totales := v_totales || pg_catalog.jsonb_build_object('arboles_equivalentes',
    case when public.factor_co2('CO2_ABSORCION_ARBOL', p_hasta) > 0 and (v_totales->'actual'->>'tco2_evitadas')::double precision > 0
         then pg_catalog.round(((v_totales->'actual'->>'tco2_evitadas')::numeric * 1000 / public.factor_co2('CO2_ABSORCION_ARBOL', p_hasta))) end);

  -- Consumo por día del conjunto
  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('fecha', g.f::date,
           'electricidad', x.electricidad, 'gas', x.gas, 'agua', x.agua, 'renovable', x.renovable) order by g.f)
    into v_diario
  from pg_catalog.generate_series(p_desde, p_hasta, interval '1 day') g(f)
  left join lateral (
    select pg_catalog.round(sum(r.valor) filter (where r.indicador = 'CONSUMO_ELECTRICIDAD')::numeric, 1) as electricidad,
           pg_catalog.round(sum(r.valor) filter (where r.indicador = 'CONSUMO_GAS')::numeric, 1) as gas,
           pg_catalog.round(sum(r.valor) filter (where r.indicador = 'CONSUMO_AGUA')::numeric, 2) as agua,
           pg_catalog.round(sum(r.valor) filter (where r.indicador like 'GENERACION_%')::numeric, 1) as renovable
    from public.resumenes_diarios r where r.id_edificio = any (p_edificios) and r.fecha = g.f::date
  ) x on true;

  -- Fuera del horario de uso: de los informes de cada edificio del mismo periodo (solo semanal y mensual)
  select case when count(*) filter (where e->'horario'->>'fuera_kwh' is not null) > 0 then pg_catalog.jsonb_build_object(
           'total_kwh', sum((e->'horario'->>'total_kwh')::double precision) filter (where e->'horario'->>'fuera_kwh' is not null),
           'fuera_kwh', sum((e->'horario'->>'fuera_kwh')::double precision),
           'fuera_pct', pg_catalog.round((sum((e->'horario'->>'fuera_kwh')::double precision)
                         / nullif(sum((e->'horario'->>'total_kwh')::double precision) filter (where e->'horario'->>'fuera_kwh' is not null), 0) * 100)::numeric, 1),
           'edificios', count(*) filter (where e->'horario'->>'fuera_kwh' is not null)) end
  into v_horario
  from pg_catalog.jsonb_array_elements(v_edificios) e;

  -- Indicadores normalizados del conjunto en el periodo (suma de numeradores entre suma de denominadores
  -- con la superficie de cada edificio) frente al mismo periodo del año pasado, solo edificios comparables
  with ids(id, orden) as (
    values ('ENERGIA_FINAL_M2', 1), ('PRIMARIA_NREN_M2', 2), ('CARBONO_M2', 3), ('RER', 4), ('AGUA_M2', 5), ('DATOS_DISPONIBILIDAD', 6)
  ),
  cat as (
    select e.id as id_edificio, e.superficie_climatizada_m2 as sup, k.*
    from public.edificios e cross join lateral private.catalogo_indicadores(e.id) k
    where e.id = any (p_edificios) and k.id in (select id from ids)
  ),
  agg as (
    select d.id_edificio, d.indicador,
           sum(d.num) filter (where d.fecha between p_desde and p_hasta) as n1,
           sum(d.den) filter (where d.fecha between p_desde and p_hasta) as d1,
           sum(d.num) filter (where d.fecha < p_desde) as n0,
           sum(d.den) filter (where d.fecha < p_desde) as d0,
           count(*) filter (where d.fecha between p_desde and p_hasta and d.muestras > 0) as dias1,
           count(*) filter (where d.fecha < p_desde and d.muestras > 0) as dias0
    from public.indicadores_diarios d
    where d.id_edificio = any (p_edificios) and d.indicador in (select id from ids)
      and (d.fecha between p_desde and p_hasta
           or d.fecha between (p_desde - interval '1 year')::date and (p_hasta - interval '1 year')::date)
    group by 1, 2
  ),
  p as (
    select c.*, a.n1, a.d1, a.n0, a.d0, coalesce(a.dias1, 0) as dias1,
           c.disponible and a.dias1 > 0 and a.dias0 >= 0.9 * a.dias1 as comparable
    from cat c left join agg a on a.id_edificio = c.id_edificio and a.indicador = c.id
  ),
  conj as (
    select p.id, min(p.nombre) as nombre, min(p.unidad) as unidad, min(p.norma) as norma,
           count(*) filter (where p.disponible and p.dias1 > 0) as con_valor, count(*) filter (where p.comparable) as comparables,
           case when private.indicador_por_m2(p.id) and bool_or(p.d1 is not null) then
                  private.valor_indicador(p.id, sum(p.n1) filter (where p.disponible), sum(p.d1 * p.sup) filter (where p.disponible), 1)
                when private.indicador_por_m2(p.id) then
                  private.valor_indicador(p.id, sum(p.n1) filter (where p.disponible and p.n1 is not null), null, sum(p.sup) filter (where p.disponible and p.n1 is not null))
                else private.valor_indicador(p.id, sum(p.n1) filter (where p.disponible), sum(p.d1) filter (where p.disponible), 1) end as valor,
           case when private.indicador_por_m2(p.id) and bool_or(p.d1 is not null) then
                  private.valor_indicador(p.id, sum(p.n1) filter (where p.comparable), sum(p.d1 * p.sup) filter (where p.comparable), 1)
                when private.indicador_por_m2(p.id) then
                  private.valor_indicador(p.id, sum(p.n1) filter (where p.comparable), null, sum(p.sup) filter (where p.comparable))
                else private.valor_indicador(p.id, sum(p.n1) filter (where p.comparable), sum(p.d1) filter (where p.comparable), 1) end as act_cmp,
           case when private.indicador_por_m2(p.id) and bool_or(p.d0 is not null) then
                  private.valor_indicador(p.id, sum(p.n0) filter (where p.comparable), sum(p.d0 * p.sup) filter (where p.comparable), 1)
                when private.indicador_por_m2(p.id) then
                  private.valor_indicador(p.id, sum(p.n0) filter (where p.comparable), null, sum(p.sup) filter (where p.comparable))
                else private.valor_indicador(p.id, sum(p.n0) filter (where p.comparable), sum(p.d0) filter (where p.comparable), 1) end as ant_cmp
    from p group by p.id
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
           'id', conj.id, 'nombre', conj.nombre, 'unidad', conj.unidad, 'norma', conj.norma, 'valor', conj.valor,
           'con_valor', conj.con_valor, 'comparables', conj.comparables,
           'variacion', case when conj.ant_cmp is not null and conj.ant_cmp <> 0 and conj.act_cmp is not null
                             then pg_catalog.round(((conj.act_cmp - conj.ant_cmp) / abs(conj.ant_cmp) * 100)::numeric, 1) end)
         order by ids.orden), '[]'::jsonb)
  into v_indicadores
  from conj join ids on ids.id = conj.id
  where conj.con_valor > 0;

  -- Alarmas del conjunto: totales, tiempos medios, las que más han saltado y las muy críticas
  with ed as (
    select e.id, e.nombre, (p_desde::timestamp at time zone e.zona_horaria) as ini, ((p_hasta + 1)::timestamp at time zone e.zona_horaria) as fin
    from public.edificios e where e.id = any (p_edificios)
  ),
  ev as (
    select ed.nombre as edificio, n.codigo as nivel, ra.nombre as regla, ea.fecha_inicio, ea.mensaje, ea.estado,
           extract(epoch from ea.fecha_reconocimiento - ea.fecha_inicio) / 60 as min_rec,
           extract(epoch from coalesce(ea.fecha_resuelta, ea.fecha_cierre) - ea.fecha_inicio) / 60 as min_res
    from public.eventos_alarma ea
    join public.reglas_alarma ra on ra.id = ea.id_regla_alarma
    join ed on ed.id = ra.id_edificio
    join public.niveles_alarma n on n.id = ra.id_nivel_alarma
    where ea.fecha_inicio >= ed.ini and ea.fecha_inicio < ed.fin
  )
  select pg_catalog.jsonb_build_object(
    'total', (select count(*) from ev),
    'muy_criticas', (select count(*) from ev where nivel = 'MUY_CRITICA'),
    'criticas', (select count(*) from ev where nivel = 'CRITICA'),
    'avisos', (select count(*) from ev where nivel = 'AVISO'),
    'sin_comunicacion', (select sum((e->>'sin_comunicacion')::integer) from pg_catalog.jsonb_array_elements(v_edificios) e),
    'abiertas_al_final', (select sum((e->>'abiertas_al_final')::integer) from pg_catalog.jsonb_array_elements(v_edificios) e),
    'min_reconocer_medio', (select pg_catalog.round(avg(min_rec)::numeric) from ev where min_rec is not null),
    'min_resolver_medio', (select pg_catalog.round(avg(min_res)::numeric) from ev where min_res is not null),
    'por_regla', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('regla', regla, 'edificio', edificio, 'nivel', nivel, 'veces', n)
                                   order by n desc, edificio, regla)
                           from (select regla, edificio, nivel, count(*) as n from ev group by 1, 2, 3 order by 4 desc, 2, 1 limit 10) x), '[]'::jsonb),
    'lista_muy_criticas', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'edificio', edificio, 'regla', regla, 'detalle', mensaje, 'desde', fecha_inicio, 'estado', estado,
        'minutos', pg_catalog.round(min_res::numeric), 'minutos_reconocer', pg_catalog.round(min_rec::numeric)) order by fecha_inicio)
      from (select * from ev where nivel = 'MUY_CRITICA' order by fecha_inicio limit 30) m), '[]'::jsonb))
  into v_alarmas;

  select pg_catalog.jsonb_build_object(
    'pct_datos', private.valor_indicador('DATOS_DISPONIBILIDAD', sum(d.num), sum(d.den), null),
    'con_huecos', (select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('edificio', e->>'nombre',
                     'pct', pg_catalog.round((e->>'pct_datos')::numeric, 0)) order by (e->>'pct_datos')::numeric), '[]'::jsonb)
                   from pg_catalog.jsonb_array_elements(v_edificios) e where (e->>'pct_datos')::numeric < 95))
  into v_datos
  from public.indicadores_diarios d
  where d.id_edificio = any (p_edificios) and d.indicador = 'DATOS_DISPONIBILIDAD' and d.fecha between p_desde and p_hasta;

  return pg_catalog.jsonb_build_object(
    'tipo', p_tipo, 'desde', p_desde, 'hasta', p_hasta, 'dias', v_dias,
    'periodo_anterior', pg_catalog.jsonb_build_object('desde', v_ant_desde, 'hasta', v_ant_hasta),
    'cliente', pg_catalog.jsonb_build_object('id', v_cli.id, 'nombre', v_cli.nombre, 'codigo', v_cli.codigo),
    'zona_horaria', v_zona,
    'marca', pg_catalog.jsonb_build_object('partner', v_partner,
      'plataforma', (select valor_texto from public.parametros_saas where codigo = 'NOMBRE_PLATAFORMA' and activo limit 1)),
    'factores_co2', pg_catalog.jsonb_build_object('electricidad', public.factor_co2('FACTOR_CO2_ELECTRICIDAD', p_hasta),
      'gas', public.factor_co2('FACTOR_CO2_GAS', p_hasta), 'absorcion_arbol_kg', public.factor_co2('CO2_ABSORCION_ARBOL', p_hasta)),
    'totales', v_totales, 'diario', coalesce(v_diario, '[]'::jsonb), 'horario', v_horario,
    'indicadores', v_indicadores, 'alarmas', v_alarmas, 'datos', v_datos,
    'edificios', coalesce(v_edificios, '[]'::jsonb));
end;
$$;
revoke all on function private.calcular_informe_cliente(uuid, uuid[], text, date, date) from public, anon, authenticated;

-- 4. Guardar y generar
create or replace function private.guardar_informe_cliente(p_id_cliente uuid, p_edificios uuid[], p_tipo text, p_desde date, p_hasta date,
                                                           p_titulo text default null, p_usuario uuid default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_edificios uuid[] := (select pg_catalog.array_agg(distinct x order by x) from pg_catalog.unnest(p_edificios) x);
  v_datos jsonb := private.calcular_informe_cliente(p_id_cliente, v_edificios, p_tipo, p_desde, p_hasta);
begin
  if p_tipo = 'PERSONALIZADO' then
    insert into public.informes_cliente (id_cliente, tipo, desde, hasta, edificios, titulo, datos, generado_por)
    values (p_id_cliente, p_tipo, p_desde, p_hasta, v_edificios, nullif(pg_catalog.btrim(p_titulo), ''), v_datos, p_usuario)
    returning id into v_id;
  else
    insert into public.informes_cliente (id_cliente, tipo, desde, hasta, edificios, datos, generado_por)
    values (p_id_cliente, p_tipo, p_desde, p_hasta, v_edificios, v_datos, p_usuario)
    on conflict (id_cliente, tipo, desde) where tipo <> 'PERSONALIZADO'
    do update set datos = excluded.datos, hasta = excluded.hasta, edificios = excluded.edificios,
                  generado_en = pg_catalog.now(), generado_por = excluded.generado_por, activo = true
    returning id into v_id;
  end if;
  return v_id;
end;
$$;
revoke all on function private.guardar_informe_cliente(uuid, uuid[], text, date, date, text, uuid) from public, anon, authenticated;

-- Los edificios activos del cliente (los del informe automático)
create or replace function private.edificios_cliente(p_id_cliente uuid)
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(pg_catalog.array_agg(e.id order by e.id), '{}') from public.edificios e where e.id_cliente = p_id_cliente and e.activo;
$$;
revoke all on function private.edificios_cliente(uuid) from public, anon, authenticated;

-- A demanda: usuarios del cliente y del Partner, con los edificios que elijan (todos accesibles para ellos)
create or replace function public.generar_informe_cliente(p_id_cliente uuid, p_edificios uuid[], p_desde date, p_hasta date,
                                                          p_titulo text default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_zona text;
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'VER_EDIFICIO') then
    raise exception 'Sin permiso para generar informes de este cliente' using errcode = '42501';
  end if;
  if coalesce(pg_catalog.cardinality(p_edificios), 0) = 0 then
    raise exception 'Elija al menos un edificio' using errcode = '22023';
  end if;
  if exists (select 1 from pg_catalog.unnest(p_edificios) x
             where not exists (select 1 from public.edificios e where e.id = x and e.id_cliente = p_id_cliente)
                or not private.usuario_tiene_acceso_edificio(x)) then
    raise exception 'Hay edificios que no son de este cliente o a los que no tiene acceso' using errcode = '42501';
  end if;
  select coalesce(min(zona_horaria), 'Europe/Madrid') into v_zona from public.edificios where id = any (p_edificios);
  if p_desde is null or p_hasta is null or p_hasta < p_desde then
    raise exception 'Periodo no válido' using errcode = '22023';
  end if;
  if p_hasta >= (pg_catalog.now() at time zone v_zona)::date then
    raise exception 'El periodo tiene que acabar como muy tarde ayer' using errcode = '22023';
  end if;
  if p_hasta - p_desde > 366 then
    raise exception 'El periodo no puede pasar de un año' using errcode = '22023';
  end if;
  return private.guardar_informe_cliente(p_id_cliente, p_edificios, 'PERSONALIZADO', p_desde, p_hasta, p_titulo, private.usuario_actual());
end;
$$;
revoke all on function public.generar_informe_cliente(uuid, uuid[], date, date, text) from public, anon;
grant execute on function public.generar_informe_cliente(uuid, uuid[], date, date, text) to authenticated;

-- El Partner puede generar (o volver a generar) el automático de la última semana o mes cerrados
create or replace function public.generar_informe_cliente_periodo(p_id_cliente uuid, p_tipo text, p_fecha date default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_p record;
  v_edificios uuid[] := private.edificios_cliente(p_id_cliente);
  v_zona text;
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para generar los informes de este cliente' using errcode = '42501';
  end if;
  if p_tipo not in ('SEMANAL', 'MENSUAL') then
    raise exception 'Tipo de informe no válido' using errcode = '22023';
  end if;
  if pg_catalog.cardinality(v_edificios) = 0 then
    raise exception 'El cliente no tiene edificios activos' using errcode = '22023';
  end if;
  select coalesce(min(zona_horaria), 'Europe/Madrid') into v_zona from public.edificios where id = any (v_edificios);
  select * into v_p from private.periodo_informe(p_tipo, coalesce(p_fecha, (pg_catalog.now() at time zone v_zona)::date));
  return private.guardar_informe_cliente(p_id_cliente, v_edificios, p_tipo, v_p.desde, v_p.hasta, null, private.usuario_actual());
end;
$$;
revoke all on function public.generar_informe_cliente_periodo(uuid, text, date) from public, anon;
grant execute on function public.generar_informe_cliente_periodo(uuid, text, date) to authenticated;

-- Quitar un informe a demanda de la lista: quien lo generó o el Partner (baja lógica)
create or replace function public.retirar_informe_cliente(p_id_informe uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  i public.informes_cliente%rowtype;
begin
  select * into i from public.informes_cliente where id = p_id_informe and activo;
  if i.id is null or i.tipo <> 'PERSONALIZADO'
     or not (i.generado_por = private.usuario_actual() or private.usuario_puede_cliente(i.id_cliente, 'MODIFICAR_EDIFICIO')) then
    raise exception 'Informe inexistente o sin permiso' using errcode = '42501';
  end if;
  update public.informes_cliente set activo = false where id = p_id_informe;
end;
$$;
revoke all on function public.retirar_informe_cliente(uuid) from public, anon;
grant execute on function public.retirar_informe_cliente(uuid) to authenticated;

-- 5. Emails y destinatarios (como en el edificio)
-- Recibe el informe quien alcanza todos los edificios que incluye
create or replace function private.usuario_alcanza_edificios(p_id_usuario uuid, p_edificios uuid[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not exists (select 1 from pg_catalog.unnest(p_edificios) x where not private.usuario_alcanza_edificio(p_id_usuario, x));
$$;
revoke all on function private.usuario_alcanza_edificios(uuid, uuid[]) from public, anon, authenticated;

create or replace function private.encolar_email_informe_cliente(p_id_informe uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n integer;
begin
  insert into public.notificaciones (tipo, canal, id_usuario, destinatario, motivo, mensaje, datos)
  select 'INFORME', 'EMAIL', u.id, u.email, 'INF_CLIENTE_' || i.tipo,
         case i.tipo when 'SEMANAL' then 'Informe semanal' else 'Informe mensual' end || ' · ' || c.nombre,
         pg_catalog.jsonb_build_object('id_informe_cliente', i.id, 'id_cliente', c.id, 'cliente', c.nombre, 'tipo', i.tipo,
           'desde', i.desde, 'hasta', i.hasta, 'edificios', pg_catalog.cardinality(i.edificios),
           'totales', i.datos->'totales', 'horario', i.datos->'horario', 'marca', i.datos->'marca',
           'alarmas', (i.datos->'alarmas') - 'lista_muy_criticas' - 'por_regla')
  from public.informes_cliente i
  join public.clientes c on c.id = i.id_cliente
  join public.informes_cliente_destinatarios d on d.id_cliente = i.id_cliente
       and ((i.tipo = 'SEMANAL' and d.semanal) or (i.tipo = 'MENSUAL' and d.mensual))
  join public.usuarios u on u.id = d.id_usuario and u.activo
  where i.id = p_id_informe and i.activo and i.tipo <> 'PERSONALIZADO' and private.usuario_alcanza_edificios(u.id, i.edificios)
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function private.encolar_email_informe_cliente(uuid) from public, anon, authenticated;

create or replace function public.enviar_informe_cliente(p_id_informe uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cliente uuid;
  v_n integer;
begin
  select id_cliente into v_cliente from public.informes_cliente where id = p_id_informe and activo and tipo <> 'PERSONALIZADO';
  if v_cliente is null or not private.usuario_puede_cliente(v_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Informe inexistente o sin permiso' using errcode = '42501';
  end if;
  delete from public.notificaciones where motivo in ('INF_CLIENTE_SEMANAL', 'INF_CLIENTE_MENSUAL')
    and datos->>'id_informe_cliente' = p_id_informe::text and estado in ('ENVIADA', 'ERROR');
  v_n := private.encolar_email_informe_cliente(p_id_informe);
  if v_n > 0 then perform private.llamar_api_avisos(); end if;
  return v_n;
end;
$$;
revoke all on function public.enviar_informe_cliente(uuid) from public, anon;
grant execute on function public.enviar_informe_cliente(uuid) to authenticated;

create or replace function public.destinatarios_informes_cliente(p_id_cliente uuid)
returns table (id uuid, nombre text, email text, rol text, semanal boolean, mensual boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_edificios uuid[] := private.edificios_cliente(p_id_cliente);
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para configurar los informes de este cliente' using errcode = '42501';
  end if;
  return query
  select u.id, pg_catalog.concat_ws(' ', u.nombre, u.apellidos)::text, u.email::text, r.nombre::text,
         coalesce(d.semanal, false), coalesce(d.mensual, false)
  from public.usuarios u join public.roles r on r.id = u.id_rol
  left join public.informes_cliente_destinatarios d on d.id_cliente = p_id_cliente and d.id_usuario = u.id
  where u.activo and r.codigo <> 'ADMIN_SAAS' and pg_catalog.cardinality(v_edificios) > 0
    and private.usuario_alcanza_edificios(u.id, v_edificios)
  order by private.tipo_rol(r.codigo) desc, u.nombre;
end;
$$;
revoke all on function public.destinatarios_informes_cliente(uuid) from public, anon;
grant execute on function public.destinatarios_informes_cliente(uuid) to authenticated;

create or replace function public.guardar_destinatarios_informes_cliente(p_id_cliente uuid, p_semanal uuid[], p_mensual uuid[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  u uuid;
  v_edificios uuid[] := private.edificios_cliente(p_id_cliente);
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para configurar los informes de este cliente' using errcode = '42501';
  end if;
  foreach u in array coalesce(p_semanal, '{}') || coalesce(p_mensual, '{}') loop
    if not private.usuario_alcanza_edificios(u, v_edificios) then
      raise exception 'Un destinatario no tiene acceso a todos los edificios del cliente' using errcode = '22023';
    end if;
  end loop;
  delete from public.informes_cliente_destinatarios where id_cliente = p_id_cliente;
  insert into public.informes_cliente_destinatarios (id_cliente, id_usuario, semanal, mensual)
  select p_id_cliente, x, x = any (coalesce(p_semanal, '{}')), x = any (coalesce(p_mensual, '{}'))
  from (select distinct pg_catalog.unnest(coalesce(p_semanal, '{}') || coalesce(p_mensual, '{}')) as x) y;
end;
$$;
revoke all on function public.guardar_destinatarios_informes_cliente(uuid, uuid[], uuid[]) from public, anon;
grant execute on function public.guardar_destinatarios_informes_cliente(uuid, uuid[], uuid[]) to authenticated;

-- 6. Cada mañana: primero los de cada edificio (056) y después el de cada cliente con todos sus edificios
create or replace function public.preparar_informes(p_fecha date default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  e record;
  v_hoy date;
  v_p record;
  v_id uuid;
  v_inf integer := 0;
  v_cli integer := 0;
  v_emails integer := 0;
  t text;
begin
  for e in select id, zona_horaria from public.edificios where activo loop
    v_hoy := coalesce(p_fecha, (pg_catalog.now() at time zone e.zona_horaria)::date);
    foreach t in array array['SEMANAL', 'MENSUAL'] loop
      continue when t = 'SEMANAL' and extract(isodow from v_hoy) <> 1;
      continue when t = 'MENSUAL' and extract(day from v_hoy) <> 1;
      select * into v_p from private.periodo_informe(t, v_hoy);
      continue when exists (select 1 from public.informes where id_edificio = e.id and tipo = t and desde = v_p.desde);
      continue when not exists (select 1 from public.resumenes_diarios where id_edificio = e.id and fecha between v_p.desde and v_p.hasta);
      begin
        v_id := private.guardar_informe(e.id, t, v_p.desde, v_p.hasta);
        v_emails := v_emails + private.encolar_email_informe(v_id);
        v_inf := v_inf + 1;
      exception when others then
        raise warning 'Informe % del edificio %: %', t, e.id, sqlerrm;   -- un edificio con problemas no para el resto
      end;
    end loop;
  end loop;

  -- Informe del cliente (D68): todos sus edificios activos
  for e in select c.id, min(ed.zona_horaria) as zona_horaria, pg_catalog.array_agg(ed.id order by ed.id) as edificios
           from public.clientes c join public.edificios ed on ed.id_cliente = c.id and ed.activo
           group by c.id loop
    v_hoy := coalesce(p_fecha, (pg_catalog.now() at time zone e.zona_horaria)::date);
    foreach t in array array['SEMANAL', 'MENSUAL'] loop
      continue when t = 'SEMANAL' and extract(isodow from v_hoy) <> 1;
      continue when t = 'MENSUAL' and extract(day from v_hoy) <> 1;
      select * into v_p from private.periodo_informe(t, v_hoy);
      continue when exists (select 1 from public.informes_cliente where id_cliente = e.id and tipo = t and desde = v_p.desde);
      continue when not exists (select 1 from public.resumenes_diarios where id_edificio = any (e.edificios) and fecha between v_p.desde and v_p.hasta);
      begin
        v_id := private.guardar_informe_cliente(e.id, e.edificios, t, v_p.desde, v_p.hasta);
        v_emails := v_emails + private.encolar_email_informe_cliente(v_id);
        v_cli := v_cli + 1;
      exception when others then
        raise warning 'Informe % del cliente %: %', t, e.id, sqlerrm;
      end;
    end loop;
  end loop;

  if v_emails > 0 then perform private.llamar_api_avisos(); end if;
  return pg_catalog.jsonb_build_object('informes', v_inf, 'informes_cliente', v_cli, 'emails', v_emails);
end;
$$;
revoke all on function public.preparar_informes(date) from public, anon, authenticated;
grant execute on function public.preparar_informes(date) to service_role;

commit;
