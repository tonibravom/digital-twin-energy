-- =========================================================
-- 062 · Indicadores normalizados guardados por día (D64, 30/11/2026)
--
-- 061 calculaba los indicadores al consultar: con un edificio real (muchos
-- sensores y años de histórico) la ficha del año móvil superaba el tiempo
-- máximo de la consulta. Como los KPI (resumenes_diarios), ahora se guardan
-- por día las partes de cada indicador (numerador y denominador, que se suman):
--   · indicadores_diarios (edificio, fecha, indicador, num, den, muestras).
--   · Cola indicadores_pendientes: la llenan el motor (cada día que recalcula
--     un resumen diario), los cambios en las máquinas de climatización (sus
--     dos últimos años) y recalcular_indicadores (p. ej. tras cambiar los
--     coeficientes de paso o los parámetros de grados-día).
--   · pg_cron «indicadores_15min» (10 minutos después del motor) procesa la
--     cola por edificio y mes: indicadores_ejecutar().
--   · Al aplicar esta migración se encolan los dos últimos años de todos los
--     edificios: la primera ejecución puede tardar varios ciclos.
-- La ficha del año móvil y las series por días, semanas, meses y años leen la
-- tabla; las series cada 15 minutos o por horas se siguen calculando al vuelo
-- (periodos cortos).
-- =========================================================
begin;

-- 1. Tablas
create table if not exists public.indicadores_diarios (
  id_edificio uuid not null references public.edificios(id) on delete restrict,
  fecha date not null,
  indicador varchar(60) not null,
  num double precision,
  den double precision,
  muestras integer not null default 0,
  actualizado timestamptz not null default now(),
  primary key (id_edificio, fecha, indicador)
);
alter table public.indicadores_diarios enable row level security;
comment on table public.indicadores_diarios is
  'Partes diarias de los indicadores normalizados (D64): valor de un periodo = suma(num) / suma(den), por m² y escala. Las escribe indicadores_ejecutar().';

create table if not exists public.indicadores_pendientes (
  id_edificio uuid not null references public.edificios(id) on delete restrict,
  fecha date not null,
  creado timestamptz not null default now(),
  primary key (id_edificio, fecha)
);
alter table public.indicadores_pendientes enable row level security;

-- Lectura: quien ve las lecturas del edificio (como sus series). Escritura: solo el cálculo.
drop policy if exists indicadores_diarios_select on public.indicadores_diarios;
create policy indicadores_diarios_select on public.indicadores_diarios
for select to authenticated
using (id_edificio in (select private.edificios_accesibles()) and (select private.usuario_tiene_permiso('VER_LECTURAS')));
revoke all on public.indicadores_diarios from anon;
grant select on public.indicadores_diarios to authenticated;
revoke all on public.indicadores_pendientes from anon, authenticated;

-- 2. Qué hay que recalcular
-- Cada día que el motor (o una importación) escribe en los resúmenes diarios
create or replace function private.encolar_indicadores_resumenes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.indicadores_pendientes (id_edificio, fecha)
  select distinct n.id_edificio, n.fecha from nuevos n
  on conflict do nothing;
  return null;
end;
$$;
revoke all on function private.encolar_indicadores_resumenes() from public, anon, authenticated;
drop trigger if exists trg_encolar_indicadores on public.resumenes_diarios;
create trigger trg_encolar_indicadores after insert on public.resumenes_diarios
referencing new table as nuevos
for each statement execute function private.encolar_indicadores_resumenes();

-- Recalcular un edificio entre dos fechas (por defecto, los dos últimos años)
create or replace function private.encolar_indicadores(p_id_edificio uuid, p_desde date default null, p_hasta date default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hoy date;
  v_n integer;
begin
  select (pg_catalog.now() at time zone zona_horaria)::date into v_hoy from public.edificios where id = p_id_edificio;
  insert into public.indicadores_pendientes (id_edificio, fecha)
  select p_id_edificio, d::date
  from pg_catalog.generate_series(coalesce(p_desde, v_hoy - 730), least(coalesce(p_hasta, v_hoy), v_hoy), interval '1 day') d
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function private.encolar_indicadores(uuid, date, date) from public, anon, authenticated;

create or replace function public.recalcular_indicadores(p_id_edificio uuid, p_desde date default null, p_hasta date default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not (private.sin_usuario_plataforma() or private.usuario_puede_edificio(p_id_edificio, 'MODIFICAR_EDIFICIO')) then
    raise exception 'Sin permiso para recalcular los indicadores de este edificio';
  end if;
  return private.encolar_indicadores(p_id_edificio, p_desde, p_hasta);
end;
$$;

-- Las máquinas de climatización cambian el calor y el frío útiles y los grados-día
create or replace function private.encolar_indicadores_maquina()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.encolar_indicadores(coalesce(new.id_edificio, old.id_edificio));
  return null;
end;
$$;
revoke all on function private.encolar_indicadores_maquina() from public, anon, authenticated;
drop trigger if exists trg_encolar_indicadores_maquina on public.maquinas_climatizacion;
create trigger trg_encolar_indicadores_maquina after insert or update on public.maquinas_climatizacion
for each row execute function private.encolar_indicadores_maquina();

-- 3. Cálculo de un edificio y un tramo de días (todos los indicadores de su catálogo)
create or replace function private.calcular_indicadores_dias(p_id_edificio uuid, p_desde date, p_hasta date)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_z text;
  v_n integer;
begin
  select zona_horaria into v_z from public.edificios where id = p_id_edificio;
  delete from public.indicadores_diarios where id_edificio = p_id_edificio and fecha between p_desde and p_hasta;
  insert into public.indicadores_diarios (id_edificio, fecha, indicador, num, den, muestras)
  select p_id_edificio, (p.instante at time zone v_z)::date, p.indicador, sum(p.num), sum(p.den), sum(p.muestras)::integer
  from private.partes_indicadores(p_id_edificio,
         array(select c.id from private.catalogo_indicadores(p_id_edificio) c),
         p_desde::timestamp at time zone v_z, (p_hasta + 1)::timestamp at time zone v_z, 'dia') p
  group by 2, 3
  on conflict (id_edificio, fecha, indicador) do update
    set num = excluded.num, den = excluded.den, muestras = excluded.muestras, actualizado = pg_catalog.now();
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function private.calcular_indicadores_dias(uuid, date, date) from public, anon, authenticated;

-- Siguiente tramo de la cola: un edificio y un mes (los días pendientes de ese mes)
create or replace function public.indicadores_procesar_siguiente()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_n integer;
begin
  select ip.id_edificio, pg_catalog.date_trunc('month', ip.fecha)::date as mes, min(ip.fecha) as desde, max(ip.fecha) as hasta
    into r
  from public.indicadores_pendientes ip
  group by 1, 2
  order by min(ip.creado), 2 desc
  limit 1;
  if r.id_edificio is null then
    return null;
  end if;
  begin
    v_n := private.calcular_indicadores_dias(r.id_edificio, r.desde, r.hasta);
  exception when others then
    raise warning 'Indicadores de % (% a %): %', r.id_edificio, r.desde, r.hasta, sqlerrm;
    v_n := -1;
  end;
  delete from public.indicadores_pendientes
  where id_edificio = r.id_edificio and fecha between r.desde and r.hasta;
  return pg_catalog.jsonb_build_object('id_edificio', r.id_edificio, 'desde', r.desde, 'hasta', r.hasta, 'filas', v_n);
end;
$$;

create or replace procedure public.indicadores_ejecutar(p_segundos integer default 240)
language plpgsql
as $$
declare
  v_fin timestamptz := pg_catalog.clock_timestamp() + pg_catalog.make_interval(secs => p_segundos);
  v_res jsonb;
begin
  -- (sin "set search_path": un procedimiento con commit no lo admite; todo va cualificado)
  if not pg_catalog.pg_try_advisory_lock(pg_catalog.hashtext('indicadores_ejecutar')) then
    raise notice 'El cálculo de indicadores ya se está ejecutando';
    return;
  end if;
  while pg_catalog.clock_timestamp() < v_fin loop
    v_res := public.indicadores_procesar_siguiente();
    exit when v_res is null;
    commit;
  end loop;
  perform pg_catalog.pg_advisory_unlock(pg_catalog.hashtext('indicadores_ejecutar'));
end;
$$;

-- 4. Lectura: series diarias o mayores y año móvil desde la tabla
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
  v_z text;
begin
  perform private.validar_serie(p_desde, p_hasta, p_granularidad, 'TODOS');
  if private.validar_indicador(p_id_edificio, p_indicador) and p_granularidad in ('15min', 'hora') then
    raise exception 'Este indicador se calcula por días: elija «Por días» o una agrupación mayor';
  end if;
  select superficie_climatizada_m2, zona_horaria into v_sup, v_z from public.edificios where id = p_id_edificio;

  if p_granularidad in ('15min', 'hora') then
    -- Periodos cortos: al vuelo, desde los valores de 15 minutos
    return query
    select p.instante, private.valor_indicador(p_indicador, sum(p.num), sum(p.den), v_sup), null::double precision,
           null::double precision, sum(p.muestras)::integer
    from private.partes_indicadores(p_id_edificio, array[p_indicador], p_desde, p_hasta, p_granularidad) p
    group by p.instante
    order by p.instante;
  else
    return query
    select private.inicio_intervalo(d.fecha::timestamp at time zone v_z, p_granularidad, v_z) as i,
           private.valor_indicador(p_indicador, sum(d.num), sum(d.den), v_sup), null::double precision,
           null::double precision, sum(d.muestras)::integer
    from public.indicadores_diarios d
    where d.id_edificio = p_id_edificio and d.indicador = p_indicador
      and d.fecha >= (p_desde at time zone v_z)::date and d.fecha <= ((p_hasta - interval '1 microsecond') at time zone v_z)::date
    group by 1
    order by 1;
  end if;
end;
$$;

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
  v_lista jsonb;
  v_pend integer;
begin
  if not private.puede_leer_lecturas_edificio(p_id_edificio) then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  select zona_horaria, superficie_climatizada_m2 into v_z, v_sup from public.edificios where id = p_id_edificio;
  if v_z is null then
    raise exception 'Edificio inexistente o sin acceso';
  end if;
  v_hoy := (pg_catalog.now() at time zone v_z)::date;
  select count(*) into v_pend from public.indicadores_pendientes where id_edificio = p_id_edificio;

  with
  cat as (select * from private.catalogo_indicadores(p_id_edificio)),
  agg as (
    select d.indicador,
           sum(d.num) filter (where d.fecha > v_hoy - 365) as n1, sum(d.den) filter (where d.fecha > v_hoy - 365) as d1,
           sum(d.num) filter (where d.fecha <= v_hoy - 365) as n0, sum(d.den) filter (where d.fecha <= v_hoy - 365) as d0,
           count(*) filter (where d.fecha > v_hoy - 365 and d.muestras > 0) as dias1,
           count(*) filter (where d.fecha <= v_hoy - 365 and d.muestras > 0) as dias0
    from public.indicadores_diarios d
    where d.id_edificio = p_id_edificio and d.fecha > v_hoy - 730 and d.fecha <= v_hoy
    group by 1
  ),
  val as (
    -- Solo se compara si los 12 meses anteriores tienen datos de casi tantos días (90 %) como los actuales
    select c.*, a.dias1, private.valor_indicador(c.id, a.n1, a.d1, v_sup) as act,
           case when a.dias0 >= 0.9 * a.dias1 then private.valor_indicador(c.id, a.n0, a.d0, v_sup) end as prev
    from cat c left join agg a on a.indicador = c.id
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', id, 'nombre', nombre, 'unidad', unidad, 'norma', norma, 'disponible', disponible, 'motivo', motivo,
      'valor', case when disponible then act end, 'anterior', case when disponible then prev end, 'dias', dias1,
      'variacion', case when disponible and prev is not null and prev <> 0 and act is not null then (act - prev) / abs(prev) * 100 end)
    order by orden, nombre), '[]'::jsonb)
  into v_lista
  from val;
  return pg_catalog.jsonb_build_object('desde', v_hoy - 364, 'hasta', v_hoy, 'superficie_climatizada', v_sup,
                                       'dias_pendientes', v_pend, 'indicadores', v_lista);
end;
$$;

-- 5. Permisos
revoke all on function public.recalcular_indicadores(uuid, date, date) from public, anon;
revoke all on function public.indicadores_procesar_siguiente() from public, anon, authenticated;
revoke all on procedure public.indicadores_ejecutar(integer) from public, anon, authenticated;
revoke all on function public.serie_indicador(uuid, text, timestamptz, timestamptz, text) from public, anon;
revoke all on function public.indicadores_anuales(uuid) from public, anon;
grant execute on function public.recalcular_indicadores(uuid, date, date) to authenticated, service_role;
grant execute on function public.indicadores_procesar_siguiente() to service_role;
grant execute on function public.serie_indicador(uuid, text, timestamptz, timestamptz, text) to authenticated, service_role;
grant execute on function public.indicadores_anuales(uuid) to authenticated, service_role;

-- 6. Dos últimos años de todos los edificios a la cola
insert into public.indicadores_pendientes (id_edificio, fecha)
select distinct rd.id_edificio, rd.fecha
from public.resumenes_diarios rd
where rd.fecha > current_date - 730 and rd.fecha <= current_date
on conflict do nothing;

-- 7. Programación: cada 15 minutos, 10 minutos después del motor
do $$
begin
  if not exists (select 1 from pg_catalog.pg_extension where extname = 'pg_cron') then
    raise notice 'pg_cron no disponible: ejecute "call public.indicadores_ejecutar()" cada 15 minutos desde el backend';
    return;
  end if;
  perform cron.unschedule(jobid) from cron.job where jobname = 'indicadores_15min';
  perform cron.schedule('indicadores_15min', '10-59/15 * * * *', 'call public.indicadores_ejecutar()');
end;
$$;

commit;
