-- =========================================================
-- 061 · Indicadores normalizados del edificio (D64, 30/11/2026)
--
-- Indicadores de las normas para el control energético de edificios.
-- Son series del edificio (gráfica de Hoy, Históricos) y, en año móvil,
-- los valores de la ficha de indicadores:
--   · Energía final por m² (UNE-EN ISO 52000-1), energía primaria total y no
--     renovable por m² (coeficientes de paso del RITE), huella de carbono
--     operativa (kgCO₂e/m²) y ratio de energía renovable RER (%).
--   · Desglose por uso significativo de la energía (% del consumo, UNE-EN 17267).
--   · Intensidad hídrica (m³/m²) y caudal mínimo nocturno (l/h) (UNE-EN ISO 46001).
--   · Disponibilidad y calidad del dato (%, UNE-EN 17267).
--   · Climatización: calor y frío útiles estimados (consumo del submedidor ×
--     rendimiento estacional declarado) y consumo de calefacción y de
--     refrigeración por grado-día y m².
--
-- Sin contadores de energía térmica el rendimiento real no se puede medir:
-- el Partner declara el rendimiento de cada máquina (SCOP/SEER preferente;
-- si no, COP/EER de placa; calderas, rendimiento en %) y le asigna su
-- submedidor. Sin submedidor o sin rendimiento la máquina no cuenta y la
-- comprobación de parametrización lo avisa (no bloquea).
--
-- Los ratios por m² usan la superficie útil climatizada, que configura el
-- Partner (comprobación bloqueante de la parametrización).
-- Línea base y desviación (ISO 50006) y benchmarking avanzado: modalidad PRO,
-- no se implementan aquí.
-- =========================================================
begin;

-- ---------------------------------------------------------
-- 1. Superficie útil climatizada del edificio
-- ---------------------------------------------------------
alter table public.edificios add column if not exists superficie_climatizada_m2 numeric(14,2);
alter table public.edificios drop constraint if exists edificios_superficie_climatizada_ck;
alter table public.edificios add constraint edificios_superficie_climatizada_ck
  check (superficie_climatizada_m2 is null or superficie_climatizada_m2 > 0);
comment on column public.edificios.superficie_climatizada_m2 is
  'Superficie útil climatizada (m²): base de los indicadores por m² (D64). La configura el Partner.';

-- ---------------------------------------------------------
-- 2. Parámetros: coeficientes de paso a energía primaria (documento reconocido
--    del RITE «Factores de emisión de CO₂ y coeficientes de paso a energía
--    primaria», versión vigente para el CTE) y grados-día (método de Eurostat)
-- ---------------------------------------------------------
insert into public.parametros_saas (codigo, nombre, valor_numerico, unidad, descripcion, fecha_inicio)
select x.codigo, x.nombre, x.valor, x.unidad, x.descripcion, date '2000-01-01'
from (values
  ('FP_TOTAL_ELECTRICIDAD', 'Coeficiente de paso a energía primaria total · electricidad de la red', 2.368, 'kWh/kWh',
   'Electricidad peninsular (RITE). Baleares 2,936; Canarias 2,924; Ceuta y Melilla 2,690'),
  ('FP_NREN_ELECTRICIDAD', 'Coeficiente de paso a energía primaria no renovable · electricidad de la red', 1.954, 'kWh/kWh',
   'Electricidad peninsular (RITE). Baleares 2,968; Canarias 2,924; Ceuta y Melilla 2,690'),
  ('FP_TOTAL_GAS', 'Coeficiente de paso a energía primaria total · gas natural', 1.195, 'kWh/kWh', 'Gas natural (RITE)'),
  ('FP_NREN_GAS', 'Coeficiente de paso a energía primaria no renovable · gas natural', 1.190, 'kWh/kWh', 'Gas natural (RITE)'),
  ('FP_TOTAL_BIOMASA', 'Coeficiente de paso a energía primaria total · biomasa', 1.037, 'kWh/kWh', 'Biomasa no densificada (RITE)'),
  ('FP_NREN_BIOMASA', 'Coeficiente de paso a energía primaria no renovable · biomasa', 0.034, 'kWh/kWh', 'Biomasa no densificada (RITE)'),
  ('GD_CALEFACCION_BASE', 'Grados-día de calefacción · temperatura base', 18, '°C',
   'Eurostat: GD = base − temperatura media del día, solo los días con media ≤ umbral'),
  ('GD_CALEFACCION_UMBRAL', 'Grados-día de calefacción · umbral', 15, '°C', 'Eurostat'),
  ('GD_REFRIGERACION_BASE', 'Grados-día de refrigeración · temperatura base', 21, '°C',
   'Eurostat: GD = temperatura media del día − base, solo los días con media ≥ umbral'),
  ('GD_REFRIGERACION_UMBRAL', 'Grados-día de refrigeración · umbral', 24, '°C', 'Eurostat'),
  ('CLIMA_ENTRETIEMPO_FRIO', 'Máquinas reversibles en entretiempo: frío a partir de', 20, '°C',
   'Fuera de las temporadas del edificio, una máquina reversible se cuenta en frío si la media exterior del día llega a este valor')
) x(codigo, nombre, valor, unidad, descripcion)
where not exists (select 1 from public.parametros_saas p where p.codigo = x.codigo and p.activo);

-- ---------------------------------------------------------
-- 3. Máquinas de climatización
-- ---------------------------------------------------------
create table if not exists public.maquinas_climatizacion (
  id uuid primary key default gen_random_uuid(),
  id_edificio uuid not null references public.edificios(id) on delete restrict,
  nombre varchar(120) not null,
  tecnologia varchar(20) not null,
  servicio varchar(20) not null,
  potencia_calor_kw numeric(10,2),
  potencia_frio_kw numeric(10,2),
  scop numeric(5,2),
  cop numeric(5,2),
  seer numeric(5,2),
  eer numeric(5,2),
  rendimiento_pct numeric(5,1),
  fabricante varchar(120),
  modelo varchar(120),
  numero_serie varchar(120),
  id_sensor uuid references public.sensores(id) on delete restrict,
  id_recinto uuid references public.recintos(id) on delete restrict,
  activo boolean not null default true,
  fecha_baja timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint maquinas_climatizacion_tecnologia_ck check (tecnologia in ('BOMBA_CALOR', 'ENFRIADORA', 'CALDERA', 'OTRA')),
  constraint maquinas_climatizacion_servicio_ck check (servicio in ('CALEFACCION', 'REFRIGERACION', 'REVERSIBLE')),
  constraint maquinas_climatizacion_caldera_ck check (tecnologia <> 'CALDERA' or servicio = 'CALEFACCION'),
  constraint maquinas_climatizacion_enfriadora_ck check (tecnologia <> 'ENFRIADORA' or servicio = 'REFRIGERACION'),
  constraint maquinas_climatizacion_rendimientos_ck check (
    (scop is null or scop between 0.5 and 15) and (cop is null or cop between 0.5 and 15)
    and (seer is null or seer between 0.5 and 15) and (eer is null or eer between 0.5 and 15)
    and (rendimiento_pct is null or rendimiento_pct between 40 and 120)),
  constraint maquinas_climatizacion_potencias_ck check (
    (potencia_calor_kw is null or potencia_calor_kw > 0) and (potencia_frio_kw is null or potencia_frio_kw > 0)),
  constraint maquinas_climatizacion_baja_ck check (activo = (fecha_baja is null))
);
alter table public.maquinas_climatizacion enable row level security;
create index if not exists ix_maquinas_climatizacion_edificio on public.maquinas_climatizacion (id_edificio) where activo;
-- Un submedidor, una máquina: si no, su consumo contaría dos veces
create unique index if not exists ux_maquinas_climatizacion_sensor on public.maquinas_climatizacion (id_sensor)
  where activo and id_sensor is not null;
comment on table public.maquinas_climatizacion is
  'Máquinas de climatización con su rendimiento declarado y su submedidor (D64). Sin submedidor o sin rendimiento no cuentan en los indicadores.';

-- Mismo edificio (regla 5) y submedidor coherente: eléctrico en bombas de calor y enfriadoras, de gas en calderas
create or replace function public.validar_maquina_climatizacion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ed uuid;
  v_tipo text;
begin
  if new.id_sensor is not null then
    select public.obtener_edificio_recinto(s.id_recinto), te.codigo into v_ed, v_tipo
    from public.sensores s left join public.tipos_energia te on te.id = s.id_tipo_energia
    where s.id = new.id_sensor;
    if v_ed is distinct from new.id_edificio then
      raise exception 'El submedidor no es de este edificio';
    end if;
    if new.tecnologia = 'CALDERA' and coalesce(v_tipo, '') <> 'GAS' then
      raise exception 'El submedidor de una caldera debe medir gas';
    end if;
    if new.tecnologia <> 'CALDERA' and coalesce(v_tipo, '') <> 'ELECTRICIDAD' then
      raise exception 'El submedidor de una máquina eléctrica debe medir electricidad';
    end if;
  end if;
  if new.id_recinto is not null and public.obtener_edificio_recinto(new.id_recinto) is distinct from new.id_edificio then
    raise exception 'El recinto no es de este edificio';
  end if;
  return new;
end;
$$;
revoke all on function public.validar_maquina_climatizacion() from public, anon, authenticated;

drop trigger if exists trg_validar_maquina_climatizacion on public.maquinas_climatizacion;
create trigger trg_validar_maquina_climatizacion
before insert or update on public.maquinas_climatizacion
for each row execute function public.validar_maquina_climatizacion();

drop trigger if exists trg_maquinas_climatizacion_updated_at on public.maquinas_climatizacion;
create trigger trg_maquinas_climatizacion_updated_at
before update on public.maquinas_climatizacion
for each row execute function public.set_updated_at();

drop trigger if exists trg_auditoria on public.maquinas_climatizacion;
create trigger trg_auditoria after insert or update or delete on public.maquinas_climatizacion
for each row execute function public.auditar_cambio();

-- Sustituir el submedidor (sustituir_sensor) pasa la máquina al sensor nuevo; las lecturas
-- antiguas siguen contando por la cadena id_sensor_anterior (motor_serie_fuente).
create or replace function private.maquina_sigue_sensor()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.id_sensor_anterior is not null then
    update public.maquinas_climatizacion set id_sensor = new.id
    where id_sensor = new.id_sensor_anterior and activo;
  end if;
  return new;
end;
$$;
revoke all on function private.maquina_sigue_sensor() from public, anon, authenticated;
drop trigger if exists trg_maquina_sigue_sensor on public.sensores;
create trigger trg_maquina_sigue_sensor after insert on public.sensores
for each row execute function private.maquina_sigue_sensor();

-- Lectura: quien ve los dispositivos del edificio. Escritura: solo por las funciones de abajo.
drop policy if exists maquinas_climatizacion_select on public.maquinas_climatizacion;
create policy maquinas_climatizacion_select on public.maquinas_climatizacion
for select to authenticated
using (private.usuario_tiene_acceso_edificio(id_edificio) and private.usuario_tiene_permiso('VER_DISPOSITIVO'));
revoke all on public.maquinas_climatizacion from anon;
grant select on public.maquinas_climatizacion to authenticated;

-- ---------------------------------------------------------
-- 4. Configuración (Partner)
-- ---------------------------------------------------------
create or replace function public.fijar_superficie_climatizada(p_id_edificio uuid, p_m2 numeric)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.usuario_puede_edificio(p_id_edificio, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para modificar el edificio';
  end if;
  if p_m2 is not null and p_m2 <= 0 then
    raise exception 'La superficie climatizada debe ser mayor que 0';
  end if;
  update public.edificios set superficie_climatizada_m2 = p_m2 where id = p_id_edificio;
end;
$$;

create or replace function public.guardar_maquina_climatizacion(p_id_edificio uuid, p_datos jsonb, p_id uuid default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_num constant text[] := array['potencia_calor_kw', 'potencia_frio_kw', 'scop', 'cop', 'seer', 'eer', 'rendimiento_pct'];
  k text;
begin
  if not private.usuario_puede_edificio(p_id_edificio, 'MODIFICAR_DISPOSITIVO') then
    raise exception 'Sin permiso para configurar las máquinas de este edificio';
  end if;
  if pg_catalog.btrim(coalesce(p_datos->>'nombre', '')) = '' then
    raise exception 'Indique el nombre de la máquina';
  end if;
  foreach k in array v_num loop
    if nullif(p_datos->>k, '') is not null and (p_datos->>k) !~ '^[0-9]+([.,][0-9]+)?$' then
      raise exception 'Valor no válido en %: %', k, p_datos->>k;
    end if;
  end loop;
  if p_id is not null and not exists (select 1 from public.maquinas_climatizacion where id = p_id and id_edificio = p_id_edificio and activo) then
    raise exception 'Máquina inexistente';
  end if;

  if p_id is null then
    insert into public.maquinas_climatizacion (id_edificio, nombre, tecnologia, servicio)
    values (p_id_edificio, pg_catalog.btrim(p_datos->>'nombre'), coalesce(p_datos->>'tecnologia', 'BOMBA_CALOR'),
            coalesce(p_datos->>'servicio', 'REVERSIBLE'))
    returning id into v_id;
  else
    v_id := p_id;
  end if;

  update public.maquinas_climatizacion set
    nombre = pg_catalog.btrim(p_datos->>'nombre'),
    tecnologia = coalesce(p_datos->>'tecnologia', tecnologia),
    servicio = coalesce(p_datos->>'servicio', servicio),
    potencia_calor_kw = pg_catalog.replace(nullif(p_datos->>'potencia_calor_kw', ''), ',', '.')::numeric,
    potencia_frio_kw = pg_catalog.replace(nullif(p_datos->>'potencia_frio_kw', ''), ',', '.')::numeric,
    scop = pg_catalog.replace(nullif(p_datos->>'scop', ''), ',', '.')::numeric,
    cop = pg_catalog.replace(nullif(p_datos->>'cop', ''), ',', '.')::numeric,
    seer = pg_catalog.replace(nullif(p_datos->>'seer', ''), ',', '.')::numeric,
    eer = pg_catalog.replace(nullif(p_datos->>'eer', ''), ',', '.')::numeric,
    rendimiento_pct = pg_catalog.replace(nullif(p_datos->>'rendimiento_pct', ''), ',', '.')::numeric,
    fabricante = nullif(pg_catalog.btrim(p_datos->>'fabricante'), ''),
    modelo = nullif(pg_catalog.btrim(p_datos->>'modelo'), ''),
    numero_serie = nullif(pg_catalog.btrim(p_datos->>'numero_serie'), ''),
    id_sensor = nullif(p_datos->>'id_sensor', '')::uuid,
    id_recinto = nullif(p_datos->>'id_recinto', '')::uuid
  where id = v_id;
  return v_id;
exception when unique_violation then
  raise exception 'Ese submedidor ya está asignado a otra máquina';
end;
$$;

create or replace function public.retirar_maquina_climatizacion(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ed uuid;
begin
  select id_edificio into v_ed from public.maquinas_climatizacion where id = p_id and activo;
  if v_ed is null or not private.usuario_puede_edificio(v_ed, 'MODIFICAR_DISPOSITIVO') then
    raise exception 'Máquina inexistente o sin permiso';
  end if;
  update public.maquinas_climatizacion set activo = false, fecha_baja = pg_catalog.now() where id = p_id;
end;
$$;

-- Avisos de una máquina: qué le falta para contar en los indicadores
create or replace function private.avisos_maquina(m public.maquinas_climatizacion)
returns text[]
language sql
stable
set search_path = ''
as $$
  select array_remove(array[
    case when m.id_sensor is null then 'sin submedidor' end,
    case when m.tecnologia = 'CALDERA' and m.rendimiento_pct is null then 'falta el rendimiento'
         when m.tecnologia <> 'CALDERA' and m.servicio in ('CALEFACCION', 'REVERSIBLE') and m.scop is null and m.cop is null
           then 'falta el SCOP o el COP' end,
    case when m.tecnologia <> 'CALDERA' and m.servicio in ('REFRIGERACION', 'REVERSIBLE') and m.seer is null and m.eer is null
           then 'falta el SEER o el EER' end
  ], null);
$$;

-- Todo lo que necesita la pantalla de configuración de indicadores
create or replace function public.configuracion_indicadores(p_id_edificio uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  if not (private.sin_usuario_plataforma()
          or (private.usuario_tiene_acceso_edificio(p_id_edificio) and private.usuario_tiene_permiso('VER_DISPOSITIVO'))) then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  with
  propuesta as (
    -- Recintos climatizados: los que tienen sensor de temperatura, sin sótanos ni zonas exteriores
    select r.nombre as recinto, pl.nombre as planta, pl.nivel, r.superficie_m2
    from public.recintos r
    join public.plantas pl on pl.id = r.id_planta and pl.id_edificio = p_id_edificio and pl.activo
    where r.activo and pl.nivel >= 0 and coalesce(r.tipo, '') <> 'ZONA_EXTERIOR'
      and exists (select 1 from public.sensores s join public.familias_sensor f on f.id = s.id_familia and f.codigo = 'TEMPERATURA'
                  where s.id_recinto = r.id and s.activo)
  ),
  maquinas as (
    select m.*, s.codigo as sensor_codigo, s.nombre as sensor_nombre, rc.nombre as recinto, private.avisos_maquina(m) as avisos
    from public.maquinas_climatizacion m
    left join public.sensores s on s.id = m.id_sensor
    left join public.recintos rc on rc.id = m.id_recinto
    where m.id_edificio = p_id_edificio and m.activo
  ),
  candidatos as (
    -- Submedidores posibles: contadores de electricidad o gas del edificio; primero los de usos de climatización
    select s.id, s.codigo, s.nombre, te.codigo as tipo_energia, u.nombre as uso,
           coalesce(up.codigo, u.codigo) = 'HVAC' as climatizacion,
           (select m.id from public.maquinas_climatizacion m where m.id_sensor = s.id and m.activo) as id_maquina
    from public.sensores s
    join public.tipos_energia te on te.id = s.id_tipo_energia and te.codigo in ('ELECTRICIDAD', 'GAS')
    join public.familias_sensor f on f.id = s.id_familia and f.codigo in ('ENERGIA', 'OTRA')
    join public.naturalezas_sensor n on n.id = s.id_naturaleza and n.codigo = 'ACUMULATIVA'
    left join public.usos_energia u on u.id = s.id_uso_energia
    left join public.usos_energia up on up.id = u.id_padre
    where s.activo and s.funcion_medidor = 'USO' and public.obtener_edificio_recinto(s.id_recinto) = p_id_edificio
  )
  select pg_catalog.jsonb_build_object(
    'superficie_util', e.superficie_util_m2,
    'superficie_construida', e.superficie_construida_m2,
    'superficie_climatizada', e.superficie_climatizada_m2,
    'propuesta', (select pg_catalog.jsonb_build_object('m2', sum(superficie_m2), 'recintos', count(*),
                    'sin_superficie', count(*) filter (where superficie_m2 is null),
                    'detalle', coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('recinto', recinto, 'planta', planta, 'm2', superficie_m2)
                                                 order by nivel, recinto), '[]'::jsonb))
                  from propuesta),
    'maquinas', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id', m.id, 'nombre', m.nombre, 'tecnologia', m.tecnologia, 'servicio', m.servicio,
        'potencia_calor_kw', m.potencia_calor_kw, 'potencia_frio_kw', m.potencia_frio_kw,
        'scop', m.scop, 'cop', m.cop, 'seer', m.seer, 'eer', m.eer, 'rendimiento_pct', m.rendimiento_pct,
        'fabricante', m.fabricante, 'modelo', m.modelo, 'numero_serie', m.numero_serie,
        'id_sensor', m.id_sensor, 'sensor', coalesce(m.sensor_nombre, m.sensor_codigo), 'id_recinto', m.id_recinto, 'recinto', m.recinto,
        'avisos', pg_catalog.to_jsonb(m.avisos)) order by m.nombre) from maquinas m), '[]'::jsonb),
    'submedidores', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id', c.id, 'codigo', c.codigo, 'nombre', c.nombre, 'tipo_energia', c.tipo_energia, 'uso', c.uso,
        'climatizacion', c.climatizacion, 'id_maquina', c.id_maquina) order by not c.climatizacion, c.nombre) from candidatos c), '[]'::jsonb),
    'puede_configurar', private.usuario_puede_edificio(p_id_edificio, 'MODIFICAR_DISPOSITIVO')
                        and private.usuario_puede_edificio(p_id_edificio, 'MODIFICAR_EDIFICIO'))
  into v
  from public.edificios e where e.id = p_id_edificio;
  if v is null then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  return v;
end;
$$;

-- ---------------------------------------------------------
-- 5. Cálculo
-- ---------------------------------------------------------
-- Temperatura media exterior de cada día local: sensor propio (recinto ZONA_EXTERIOR) o
-- las observaciones guardadas del servicio meteorológico. Hacen falta 12 horas con dato.
create or replace function private.temperatura_exterior_diaria(p_id_edificio uuid, p_desde date, p_hasta date)
returns table (fecha date, tmedia double precision)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_z text;
  v_ini timestamptz;
  v_fin timestamptz;
  v_sensores uuid[];
begin
  select zona_horaria into v_z from public.edificios where id = p_id_edificio;
  v_ini := p_desde::timestamp at time zone v_z;
  v_fin := (p_hasta + 1)::timestamp at time zone v_z;
  select coalesce(array_agg(s.id), '{}') into v_sensores
  from public.sensores s
  join public.familias_sensor f on f.id = s.id_familia and f.codigo = 'TEMPERATURA'
  join public.recintos r on r.id = s.id_recinto and r.tipo = 'ZONA_EXTERIOR'
  join public.plantas pl on pl.id = r.id_planta and pl.id_edificio = p_id_edificio;

  return query
  with
  propio as (
    select (l.fecha_hora at time zone v_z)::date as f, avg(l.valor) as t,
           count(distinct pg_catalog.date_trunc('hour', l.fecha_hora)) as horas
    from public.lecturas l
    where l.id_sensor = any (v_sensores) and l.fecha_hora >= v_ini and l.fecha_hora < v_fin
    group by 1
  ),
  servicio as (
    select (o.fecha_hora at time zone v_z)::date as f, avg(o.temperatura)::double precision as t, count(*) as horas
    from public.clima_observaciones o
    where o.id_edificio = p_id_edificio and o.fecha_hora >= v_ini and o.fecha_hora < v_fin and o.temperatura is not null
    group by 1
  )
  select d::date, coalesce(case when p.horas >= 12 then p.t end, case when sv.horas >= 12 then sv.t end)
  from pg_catalog.generate_series(p_desde, p_hasta, interval '1 day') d
  left join propio p on p.f = d::date
  left join servicio sv on sv.f = d::date;
end;
$$;

-- Consumo de las máquinas de climatización cada 15 minutos, con el servicio que dan
-- (calor o frío) y el rendimiento que se aplica. Las reversibles: temporada del edificio;
-- en entretiempo, frío si la media exterior del día llega a CLIMA_ENTRETIEMPO_FRIO.
create or replace function private.consumo_climatizacion(p_id_edificio uuid, p_desde timestamptz, p_hasta timestamptz)
returns table (instante timestamptz, fecha date, servicio text, kwh double precision, util double precision)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_z text;
begin
  select zona_horaria into v_z from public.edificios where id = p_id_edificio;
  return query
  with
  maq as (
    select m.*, s.unidad, te.codigo as tipo_energia
    from public.maquinas_climatizacion m
    join public.sensores s on s.id = m.id_sensor
    left join public.tipos_energia te on te.id = s.id_tipo_energia
    where m.id_edificio = p_id_edificio and m.activo and pg_catalog.cardinality(private.avisos_maquina(m)) = 0
  ),
  q as (
    select x.instante, (x.instante at time zone v_z)::date as fecha, mq.id, mq.servicio as serv, mq.tecnologia,
           mq.scop, mq.cop, mq.seer, mq.eer, mq.rendimiento_pct,
           x.valor * private.motor_factor_unidad(mq.unidad, 'kWh', mq.tipo_energia, (x.instante at time zone v_z)::date) as kwh
    from maq mq
    cross join lateral private.motor_serie_fuente(mq.id_sensor, p_desde, p_hasta) x
  ),
  dias as (
    select d.fecha, public.temporada_edificio(p_id_edificio, d.fecha) as temporada, d.tmedia
    from private.temperatura_exterior_diaria(p_id_edificio, (p_desde at time zone v_z)::date,
                                             ((p_hasta - interval '1 microsecond') at time zone v_z)::date) d
  ),
  modo as (
    select q.*, case
      when q.serv = 'CALEFACCION' then 'CALOR'
      when q.serv = 'REFRIGERACION' then 'FRIO'
      when di.temporada = 'INVIERNO' then 'CALOR'
      when di.temporada = 'VERANO' then 'FRIO'
      when di.tmedia >= coalesce(private.parametro_vigente('CLIMA_ENTRETIEMPO_FRIO', q.fecha), 20) then 'FRIO'
      when di.tmedia is not null then 'CALOR'
      -- Sin temperatura: de mayo a septiembre, frío
      when extract(month from q.fecha) between 5 and 9 then 'FRIO'
      else 'CALOR' end as srv
    from q left join dias di on di.fecha = q.fecha
    where q.kwh is not null
  )
  select m.instante, m.fecha, m.srv, m.kwh,
         m.kwh * case
           when m.tecnologia = 'CALDERA' then m.rendimiento_pct / 100.0
           when m.srv = 'CALOR' then coalesce(m.scop, m.cop)
           else coalesce(m.seer, m.eer) end
  from modo m;
end;
$$;

-- Catálogo de indicadores: id, nombre, unidad, norma, si se calcula por días y si este edificio lo tiene
create or replace function private.catalogo_indicadores(p_id_edificio uuid)
returns table (id text, nombre text, unidad text, norma text, diario boolean, orden integer, disponible boolean, motivo text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_sup numeric;
  v_energia boolean;
  v_agua boolean;
  v_calor boolean;
  v_frio boolean;
  v_m2 text := 'falta la superficie útil climatizada del edificio';
begin
  select e.superficie_climatizada_m2 into v_sup from public.edificios e where e.id = p_id_edificio;
  select bool_or(m.codigo in ('CONSUMO_ELECTRICIDAD', 'CONSUMO_GAS') or m.codigo like 'GENERACION\_%'),
         bool_or(m.codigo = 'CONSUMO_AGUA')
    into v_energia, v_agua
  from public.magnitudes_edificio me join public.magnitudes m on m.id = me.id_magnitud
  where me.id_edificio = p_id_edificio and me.ambito = 'EDIFICIO' and me.activa;
  select bool_or(mq.servicio in ('CALEFACCION', 'REVERSIBLE')), bool_or(mq.servicio in ('REFRIGERACION', 'REVERSIBLE'))
    into v_calor, v_frio
  from public.maquinas_climatizacion mq
  where mq.id_edificio = p_id_edificio and mq.activo and pg_catalog.cardinality(private.avisos_maquina(mq)) = 0;
  v_energia := coalesce(v_energia, false);
  v_agua := coalesce(v_agua, false);
  v_calor := coalesce(v_calor, false);
  v_frio := coalesce(v_frio, false);

  return query
  select x.id, x.nombre, x.unidad, x.norma, x.diario, x.orden,
         x.motivo is null, x.motivo
  from (values
    ('ENERGIA_FINAL_M2', 'Energía final por m²', 'kWh/m²', 'UNE-EN ISO 52000-1', false, 1,
     case when not v_energia then 'sin medidores de energía' when v_sup is null then v_m2 end),
    ('PRIMARIA_TOTAL_M2', 'Energía primaria total por m²', 'kWh/m²', 'UNE-EN ISO 52000-1', false, 2,
     case when not v_energia then 'sin medidores de energía' when v_sup is null then v_m2 end),
    ('PRIMARIA_NREN_M2', 'Energía primaria no renovable por m²', 'kWh/m²', 'UNE-EN ISO 52000-1', false, 3,
     case when not v_energia then 'sin medidores de energía' when v_sup is null then v_m2 end),
    ('CARBONO_M2', 'Huella de carbono operativa', 'kgCO₂e/m²', 'UNE-EN ISO 52000-1', false, 4,
     case when not v_energia then 'sin medidores de energía' when v_sup is null then v_m2 end),
    ('RER', 'Ratio de energía renovable (RER)', '%', 'UNE-EN ISO 52000-1', false, 5,
     case when not v_energia then 'sin medidores de energía' end),
    ('AGUA_M2', 'Intensidad hídrica', 'm³/m²', 'UNE-EN ISO 46001', false, 20,
     case when not v_agua then 'sin contador de agua' when v_sup is null then v_m2 end),
    ('CAUDAL_NOCTURNO', 'Caudal mínimo nocturno de agua (2 a 5 h)', 'l/h', 'UNE-EN ISO 46001', true, 21,
     case when not v_agua then 'sin contador de agua' end),
    ('DATOS_DISPONIBILIDAD', 'Disponibilidad del dato', '%', 'UNE-EN 17267', true, 30, null::text),
    ('DATOS_CALIDAD', 'Calidad del dato (lecturas válidas)', '%', 'UNE-EN 17267', true, 31, null::text),
    ('CALOR_UTIL', 'Calor útil estimado de la climatización', 'kWh', 'Rendimiento declarado (SCOP/COP)', false, 40,
     case when not v_calor then 'sin máquinas de calefacción con submedidor y rendimiento' end),
    ('FRIO_UTIL', 'Frío útil estimado de la climatización', 'kWh', 'Rendimiento declarado (SEER/EER)', false, 41,
     case when not v_frio then 'sin máquinas de refrigeración con submedidor y rendimiento' end),
    ('CALEFACCION_GD', 'Consumo de calefacción por grado-día y m²', 'Wh/(GD·m²)', 'Grados-día (Eurostat)', true, 42,
     case when not v_calor then 'sin máquinas de calefacción con submedidor y rendimiento' when v_sup is null then v_m2 end),
    ('REFRIGERACION_GD', 'Consumo de refrigeración por grado-día y m²', 'Wh/(GD·m²)', 'Grados-día (Eurostat)', true, 43,
     case when not v_frio then 'sin máquinas de refrigeración con submedidor y rendimiento' when v_sup is null then v_m2 end)
  ) x(id, nombre, unidad, norma, diario, orden, motivo)
  union all
  -- Desglose por uso significativo: % de cada grupo de usos del Sankey sobre el consumo
  select 'USO_PCT:' || (s->>'id'), u.nombre || ' · % del consumo', '%', 'UNE-EN 17267', false,
         10 + u.orden, true, null
  from pg_catalog.jsonb_array_elements(public.series_energia_edificio(p_id_edificio)) s
  join public.usos_energia u on u.codigo = s->>'id' and u.id_padre is null
  where v_energia;
end;
$$;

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
      select v_uso, t.instante, coalesce(u.valor, 0), t.valor, t.muestras
      from public.serie_energia(p_id_edificio, 'ENERGIA_CONSUMIDA', p_desde, p_hasta, p_granularidad) t
      left join public.serie_energia(p_id_edificio, pg_catalog.substr(v_uso, 9), p_desde, p_hasta, p_granularidad) u
        on u.instante = t.instante;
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

-- Acceso: quien ve las lecturas del edificio (o el servicio)
create or replace function private.validar_indicador(p_id_edificio uuid, p_indicador text)
returns boolean   -- true si el indicador se calcula por días
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_disp boolean;
  v_diario boolean;
  v_motivo text;
begin
  if not private.puede_leer_lecturas_edificio(p_id_edificio) or not exists (select 1 from public.edificios where id = p_id_edificio) then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  select c.disponible, c.diario, c.motivo into v_disp, v_diario, v_motivo
  from private.catalogo_indicadores(p_id_edificio) c where c.id = p_indicador;
  if v_disp is null then
    raise exception 'Indicador desconocido: %', p_indicador;
  end if;
  if not v_disp then
    raise exception 'Indicador no disponible en este edificio: %', v_motivo;
  end if;
  return v_diario;
end;
$$;

create or replace function private.valor_indicador(p_id text, p_num double precision, p_den double precision, p_sup numeric)
returns double precision
language sql
immutable
set search_path = ''
as $$
  select case
    when p_num is null then null
    when p_den is not null and p_den <= 0 then null
    else p_num / coalesce(p_den, 1)
         / case when p_id in ('ENERGIA_FINAL_M2', 'PRIMARIA_TOTAL_M2', 'PRIMARIA_NREN_M2', 'CARBONO_M2', 'AGUA_M2',
                             'CALEFACCION_GD', 'REFRIGERACION_GD') then nullif(p_sup, 0)::double precision else 1 end
         * case when p_id in ('RER', 'DATOS_DISPONIBILIDAD', 'DATOS_CALIDAD') or p_id like 'USO\_PCT:%' then 100
                when p_id in ('CALEFACCION_GD', 'REFRIGERACION_GD') then 1000 else 1 end
  end;
$$;

-- ---------------------------------------------------------
-- 6. Funciones para la web
-- ---------------------------------------------------------
-- Indicadores del edificio para los desplegables (gráfica de Hoy, Históricos) y la ficha
create or replace function public.indicadores_edificio(p_id_edificio uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.puede_leer_lecturas_edificio(p_id_edificio) or not exists (select 1 from public.edificios where id = p_id_edificio) then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  return (select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'id', c.id, 'nombre', c.nombre, 'unidad', c.unidad, 'norma', c.norma, 'diario', c.diario,
            'disponible', c.disponible, 'motivo', c.motivo) order by c.orden, c.nombre), '[]'::jsonb)
          from private.catalogo_indicadores(p_id_edificio) c);
end;
$$;

-- Serie de un indicador (mismo formato que serie_energia). Los diarios no admiten 15 min ni horas.
create or replace function public.serie_indicador(
  p_id_edificio uuid, p_indicador text, p_desde timestamptz, p_hasta timestamptz, p_granularidad text default 'dia')
returns table (instante timestamptz, valor double precision, minimo double precision, maximo double precision, muestras integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_sup numeric;
begin
  perform private.validar_serie(p_desde, p_hasta, p_granularidad, 'TODOS');
  if private.validar_indicador(p_id_edificio, p_indicador) and p_granularidad in ('15min', 'hora') then
    raise exception 'Este indicador se calcula por días: elija «Por días» o una agrupación mayor';
  end if;
  select superficie_climatizada_m2 into v_sup from public.edificios where id = p_id_edificio;
  return query
  select p.instante, private.valor_indicador(p_indicador, sum(p.num), sum(p.den), v_sup), null::double precision,
         null::double precision, sum(p.muestras)::integer
  from private.partes_indicadores(p_id_edificio, array[p_indicador], p_desde, p_hasta, p_granularidad) p
  group by p.instante
  order by p.instante;
end;
$$;

-- Valores en año móvil (los últimos 365 días hasta hoy) y los 365 anteriores, para la ficha de indicadores
create or replace function public.indicadores_anuales(p_id_edificio uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_z text;
  v_sup numeric;
  v_hoy date;
  v_fin timestamptz;
  v_ini timestamptz;
  v_ant timestamptz;
  v_lista jsonb;
begin
  if not private.puede_leer_lecturas_edificio(p_id_edificio) then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  select zona_horaria, superficie_climatizada_m2 into v_z, v_sup from public.edificios where id = p_id_edificio;
  if v_z is null then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  v_hoy := (pg_catalog.now() at time zone v_z)::date;
  v_fin := (v_hoy + 1)::timestamp at time zone v_z;
  v_ini := (v_hoy - 364)::timestamp at time zone v_z;
  v_ant := (v_hoy - 729)::timestamp at time zone v_z;

  -- Una lectura de cada familia: dos años, salvo la disponibilidad y la calidad del dato (leen todas
  -- las lecturas: solo el año actual)
  with
  cat as (select * from private.catalogo_indicadores(p_id_edificio)),
  p as materialized (
    select * from private.partes_indicadores(p_id_edificio,
      array(select id from cat where disponible and id not like 'DATOS\_%'), v_ant, v_fin, 'dia')
    union all
    select * from private.partes_indicadores(p_id_edificio,
      array(select id from cat where disponible and id like 'DATOS\_%'), v_ini, v_fin, 'dia')
  ),
  agg as (
    select p.indicador,
           sum(p.num) filter (where p.instante >= v_ini) as n1, sum(p.den) filter (where p.instante >= v_ini) as d1,
           sum(p.num) filter (where p.instante < v_ini) as n0, sum(p.den) filter (where p.instante < v_ini) as d0,
           count(*) filter (where p.instante >= v_ini) as dias1, count(*) filter (where p.instante < v_ini) as dias0
    from p group by 1
  ),
  val as (
    -- Solo se compara si los 12 meses anteriores tienen datos de casi tantos días (90 %) como los actuales
    select c.*, a.dias1, private.valor_indicador(c.id, a.n1, a.d1, v_sup) as act,
           case when a.dias0 >= 0.9 * a.dias1 then private.valor_indicador(c.id, a.n0, a.d0, v_sup) end as prev
    from cat c left join agg a on a.indicador = c.id
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', id, 'nombre', nombre, 'unidad', unidad, 'norma', norma, 'disponible', disponible, 'motivo', motivo,
      'valor', act, 'anterior', prev, 'dias', dias1,
      'variacion', case when prev is not null and prev <> 0 and act is not null then (act - prev) / abs(prev) * 100 end)
    order by orden, nombre), '[]'::jsonb)
  into v_lista
  from val;
  return pg_catalog.jsonb_build_object('desde', v_hoy - 364, 'hasta', v_hoy, 'superficie_climatizada', v_sup, 'indicadores', v_lista);
end;
$$;

-- ---------------------------------------------------------
-- 7. Comprobaciones de la parametrización (052 + superficie climatizada y máquinas)
-- ---------------------------------------------------------
create or replace function public.estado_parametrizacion_edificio(p_id_edificio uuid)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_items jsonb := '[]'::jsonb;
  v_n integer;
  v_3d boolean;
  v_sum record;
  v_sup numeric;
  v_maq record;
begin
  if not exists (select 1 from public.edificios where id = p_id_edificio) then
    raise exception 'Edificio inexistente o sin acceso';
  end if;

  select count(*) into v_n from public.plantas where id_edificio = p_id_edificio and activo;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'PLANTAS', 'bloqueante', true,
    'ok', v_n > 0, 'detalle', v_n || ' plantas');

  select count(*) into v_n from public.recintos r join public.plantas p on p.id = r.id_planta
  where p.id_edificio = p_id_edificio and r.activo;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'RECINTOS', 'bloqueante', true,
    'ok', v_n > 0, 'detalle', v_n || ' recintos');

  -- D64: base de los indicadores por m²
  select superficie_climatizada_m2 into v_sup from public.edificios where id = p_id_edificio;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'SUPERFICIE_CLIMATIZADA', 'bloqueante', true,
    'ok', v_sup is not null, 'detalle', case when v_sup is not null then pg_catalog.round(v_sup, 0) || ' m² climatizados'
                                             else 'falta la superficie útil climatizada (indicadores por m²)' end);

  select count(*) into v_n from public.conexiones where id_edificio = p_id_edificio and activo;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'CONEXIONES', 'bloqueante', true,
    'ok', v_n > 0, 'detalle', v_n || ' conexiones');

  select count(*) into v_n from public.sensores s
  where s.activo and public.obtener_edificio_recinto(s.id_recinto) = p_id_edificio;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'SENSORES', 'bloqueante', true,
    'ok', v_n > 0, 'detalle', v_n || ' sensores activos');

  select count(*) into v_n from public.sensores s
  where s.activo and s.direccion = '{}'::jsonb
    and public.obtener_edificio_recinto(s.id_recinto) = p_id_edificio;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'SENSORES_SIN_DIRECCION', 'bloqueante', false,
    'ok', v_n = 0, 'detalle', v_n || ' sensores sin dirección en el origen (no recibirán datos)');

  select count(*) into v_n from public.sensores s
  where s.activo and s.direccion <> '{}'::jsonb and s.estado_configuracion <> 'PROBADO'
    and public.obtener_edificio_recinto(s.id_recinto) = p_id_edificio;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'SENSORES_SIN_PROBAR', 'bloqueante', true,
    'ok', v_n = 0, 'detalle', v_n || ' sensores pendientes de prueba o con error');

  select count(*) into v_n from public.modalidades_edificio where id_edificio = p_id_edificio and activa;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'MODALIDAD', 'bloqueante', true,
    'ok', v_n > 0, 'detalle', case when v_n > 0 then 'asignada' else 'sin modalidad BASIC/PRO/PREMIUM' end);

  select count(*) into v_n from public.magnitudes_edificio me
  where me.id_edificio = p_id_edificio and me.activa
    and exists (select 1 from public.magnitudes_fuentes mf where mf.id_magnitud_edificio = me.id);
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'MAGNITUDES', 'bloqueante', true,
    'ok', v_n > 0, 'detalle', v_n || ' magnitudes con sensores asignados');

  select count(*) into v_n from public.suministros
  where id_edificio = p_id_edificio and activo and tipo = 'ELECTRICIDAD';
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'SUMINISTRO_ELECTRICO', 'bloqueante', true,
    'ok', v_n > 0, 'detalle', case when v_n > 0 then v_n || ' suministros eléctricos'
                                   else 'falta el suministro eléctrico del edificio' end);

  for v_sum in
    select su.nombre, su.tipo, public.parametros_faltan_suministro(su.id) as faltan,
           exists (select 1 from public.suministros_dispositivos sd
                   where sd.id_suministro = su.id and sd.activo and sd.medidor_general) as con_medidor
    from public.suministros su
    where su.id_edificio = p_id_edificio and su.activo
      and private.tipo_parametros_suministro(su.id) is not null
    order by su.tipo, su.nombre
  loop
    v_items := v_items || pg_catalog.jsonb_build_object(
      'codigo', 'MEDIDOR_GENERAL', 'bloqueante', v_sum.tipo in ('ELECTRICIDAD', 'GAS', 'GENERACION'),
      'ok', v_sum.con_medidor and pg_catalog.cardinality(v_sum.faltan) = 0,
      'detalle', case
        when not v_sum.con_medidor then '«' || v_sum.nombre || '»: falta el medidor ' || case when v_sum.tipo = 'GENERACION' then 'de producción' else 'general' end
        when pg_catalog.cardinality(v_sum.faltan) > 0 then '«' || v_sum.nombre || '»: el medidor general no mide ' || pg_catalog.array_to_string(v_sum.faltan, ', ')
        else '«' || v_sum.nombre || '»: medidor general completo' end);
  end loop;

  -- D64: cada máquina de climatización con su submedidor y su rendimiento (aviso, no bloquea)
  select count(*) as n, count(*) filter (where pg_catalog.cardinality(private.avisos_maquina(m)) > 0) as con_avisos,
         pg_catalog.string_agg('«' || m.nombre || '»: ' || pg_catalog.array_to_string(private.avisos_maquina(m), ', '), '; ' order by m.nombre)
           filter (where pg_catalog.cardinality(private.avisos_maquina(m)) > 0) as detalle
    into v_maq
  from public.maquinas_climatizacion m where m.id_edificio = p_id_edificio and m.activo;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'MAQUINAS_CLIMATIZACION', 'bloqueante', false,
    'ok', v_maq.n > 0 and v_maq.con_avisos = 0,
    'detalle', case when v_maq.n = 0 then 'sin máquinas de climatización: dé de alta cada una con su submedidor y su rendimiento'
                    when v_maq.con_avisos > 0 then v_maq.detalle
                    else v_maq.n || ' máquinas de climatización con submedidor y rendimiento' end);

  select count(*) into v_n from public.calendario_edificio
  where id_edificio = p_id_edificio
    and fecha between pg_catalog.date_trunc('year', current_date)::date
                  and (pg_catalog.date_trunc('year', current_date) + interval '1 year - 1 day')::date;
  v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'CALENDARIO', 'bloqueante', false,
    'ok', v_n > 0, 'detalle', v_n || ' días configurados este año');

  v_3d := exists (select 1 from public.complementos_edificio
                  where id_edificio = p_id_edificio and codigo = '3D' and activa);
  if v_3d then
    select count(*) into v_n from public.modelos_3d
    where id_edificio = p_id_edificio and tipo_modelo = 'EDIFICIO' and activo;
    v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'MODELO_3D', 'bloqueante', true,
      'ok', v_n > 0, 'detalle', case when v_n > 0 then 'modelo general cargado' else 'falta el modelo 3D general del edificio' end);

    select count(*) into v_n from public.sensores s
    where s.activo and public.obtener_edificio_recinto(s.id_recinto) = p_id_edificio
      and not exists (select 1 from public.ubicaciones_3d u
                      join public.modelos_3d m on m.id = u.id_modelo_3d and m.activo
                      where u.id_sensor = s.id
                         or u.id_dispositivo = s.id_dispositivo);
    v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'UBICACION_3D', 'bloqueante', false,
      'ok', v_n = 0, 'detalle', v_n || ' sensores sin posición en el modelo 3D');

    select count(*) into v_n from public.ubicaciones_3d u
    join public.modelos_3d m on m.id = u.id_modelo_3d and m.activo
    where m.id_edificio = p_id_edificio and u.por_revisar;
    v_items := v_items || pg_catalog.jsonb_build_object('codigo', 'COORDENADAS_POR_REVISAR', 'bloqueante', false,
      'ok', v_n = 0, 'detalle', v_n || ' coordenadas copiadas de una versión anterior del GLB pendientes de revisar');
  end if;

  return pg_catalog.jsonb_build_object(
    'completo', not exists (
      select 1 from pg_catalog.jsonb_array_elements(v_items) i
      where (i->>'bloqueante')::boolean and not (i->>'ok')::boolean),
    'comprobaciones', v_items);
end;
$$;

-- ---------------------------------------------------------
-- 8. Permisos
-- ---------------------------------------------------------
revoke all on function private.avisos_maquina(public.maquinas_climatizacion) from public, anon;
revoke all on function private.temperatura_exterior_diaria(uuid, date, date) from public, anon, authenticated;
revoke all on function private.consumo_climatizacion(uuid, timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.catalogo_indicadores(uuid) from public, anon, authenticated;
revoke all on function private.partes_indicadores(uuid, text[], timestamptz, timestamptz, text) from public, anon, authenticated;
revoke all on function private.validar_indicador(uuid, text) from public, anon, authenticated;
revoke all on function private.valor_indicador(text, double precision, double precision, numeric) from public, anon;
revoke all on function public.fijar_superficie_climatizada(uuid, numeric) from public, anon;
revoke all on function public.guardar_maquina_climatizacion(uuid, jsonb, uuid) from public, anon;
revoke all on function public.retirar_maquina_climatizacion(uuid) from public, anon;
revoke all on function public.configuracion_indicadores(uuid) from public, anon;
revoke all on function public.indicadores_edificio(uuid) from public, anon;
revoke all on function public.serie_indicador(uuid, text, timestamptz, timestamptz, text) from public, anon;
revoke all on function public.indicadores_anuales(uuid) from public, anon;
revoke all on function public.estado_parametrizacion_edificio(uuid) from public, anon;

grant execute on function private.avisos_maquina(public.maquinas_climatizacion) to authenticated, service_role;
grant execute on function private.valor_indicador(text, double precision, double precision, numeric) to authenticated, service_role;
grant execute on function public.fijar_superficie_climatizada(uuid, numeric) to authenticated;
grant execute on function public.guardar_maquina_climatizacion(uuid, jsonb, uuid) to authenticated;
grant execute on function public.retirar_maquina_climatizacion(uuid) to authenticated;
grant execute on function public.configuracion_indicadores(uuid) to authenticated, service_role;
grant execute on function public.indicadores_edificio(uuid) to authenticated, service_role;
grant execute on function public.serie_indicador(uuid, text, timestamptz, timestamptz, text) to authenticated, service_role;
grant execute on function public.indicadores_anuales(uuid) to authenticated, service_role;
grant execute on function public.estado_parametrizacion_edificio(uuid) to authenticated, service_role;

commit;
