-- =========================================================
-- 064 · Búsqueda en la pantalla de cliente: dirección y datos de los suministros (D66, 04/12/2026)
--
-- buscar_ambito(nivel, id, texto): los edificios del ámbito que coinciden con el texto y POR QUÉ
-- coinciden. Un solo buscador para todo:
--   · nombre y código del edificio;
--   · dirección (calle, código postal, municipio, provincia), sin acentos ni mayúsculas y con las
--     abreviaturas habituales («C/» = calle, «Pº» = paseo, «Avda.» = avenida, «Pl.» = plaza; también
--     en catalán: carrer, passeig, avinguda, plaça). Cada palabra buscada tiene que ser el principio de
--     alguna palabra de la dirección, en cualquier orden: «paseo gracia» encuentra «Pº de Gràcia, 21»;
--   · datos de los suministros: CUPS, contador de la compañía, nº de contrato o póliza, también de los
--     suministros dados de baja (una factura antigua con un contador ya sustituido);
--   · número de serie de los equipos de medida.
-- En los códigos no cuentan espacios, guiones ni puntos, y basta un trozo (el final de un CUPS).
-- Mínimo 3 caracteres. La función se ejecuta con los permisos del usuario (no es security definer):
-- RLS decide; quien no puede ver los suministros de un edificio no lo encuentra por su CUPS.
-- =========================================================
begin;

-- 1. Normalización del texto
create or replace function private.busqueda_codigo(p_texto text)
returns text
language sql
immutable
set search_path = ''
as $$
  select pg_catalog.upper(pg_catalog.regexp_replace(coalesce(p_texto, ''), '[^[:alnum:]]', '', 'g'));
$$;

-- Palabras sin acentos, en minúsculas, con las abreviaturas de vía desarrolladas y sin artículos ni preposiciones
create or replace function private.busqueda_texto(p_texto text)
returns text
language sql
immutable
set search_path = ''
as $$
  select coalesce(pg_catalog.string_agg(
           case
             when x.w in ('c', 'cl', 'cll', 'calle', 'carrer', 'cr') then 'calle'
             when x.w in ('p', 'po', 'pg', 'pso', 'pseo', 'paseo', 'passeig', 'pas') then 'paseo'
             when x.w in ('av', 'avd', 'avda', 'avenida', 'avinguda', 'avgda') then 'avenida'
             when x.w in ('pl', 'pza', 'plz', 'plza', 'plaza', 'placa') then 'plaza'
             when x.w in ('ctra', 'cra', 'carretera') then 'carretera'
             when x.w in ('rda', 'ronda') then 'ronda'
             when x.w in ('trav', 'trv', 'travesia', 'travessera', 'travessia') then 'travesia'
             when x.w in ('cmno', 'cno', 'camino', 'cami') then 'camino'
             when x.w in ('urb', 'urbanizacion', 'urbanitzacio') then 'urbanizacion'
             when x.w in ('pol', 'poligono', 'poligon') then 'poligono'
             else x.w
           end, ' ' order by x.n), '')
  from pg_catalog.regexp_split_to_table(
         pg_catalog.btrim(pg_catalog.regexp_replace(
           pg_catalog.translate(pg_catalog.lower(coalesce(p_texto, '')),
                                'áàäâãéèëêíìïîóòöôõúùüûñçºª·', 'aaaaaeeeeiiiiooooouuuuncoa.'),
           '[^a-z0-9]+', ' ', 'g')), ' ') with ordinality as x(w, n)
  where x.w <> ''
    and x.w not in ('de', 'del', 'la', 'las', 'el', 'los', 'd', 'l', 'i', 'y', 'en', 'n', 'no', 'num', 'numero', 's', 'sn');
$$;

-- ¿Todas las palabras buscadas empiezan alguna palabra del campo?
create or replace function private.busqueda_coincide(p_campo text, p_palabras text[])
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(pg_catalog.cardinality(p_palabras), 0) > 0
     and not exists (
       select 1 from pg_catalog.unnest(p_palabras) w
       where pg_catalog.strpos(' ' || private.busqueda_texto(p_campo), ' ' || w) = 0);
$$;

-- 2. Búsqueda
create or replace function public.buscar_ambito(p_nivel text, p_id uuid, p_texto text)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_codigo text := private.busqueda_codigo(p_texto);
  v_palabras text[] := pg_catalog.string_to_array(nullif(private.busqueda_texto(p_texto), ''), ' ');
  v_res jsonb;
begin
  if pg_catalog.length(v_codigo) < 3 then
    return '[]'::jsonb;
  end if;

  with
  ed as (
    select e.id, e.nombre, e.codigo, e.direccion, e.codigo_postal, e.municipio, e.provincia
    from public.edificios e
    where e.id in (select public.edificios_de_ambito(p_nivel, p_id))
  ),
  coin as (
    -- Edificio
    select ed.id as id_edificio, 1 as orden, 'NOMBRE' as campo, ed.nombre::text as valor,
           null::uuid as id_suministro, null::text as suministro, null::text as tipo, true as activo
    from ed where private.busqueda_coincide(ed.nombre, v_palabras)
    union all
    select ed.id, 2, 'CODIGO', ed.codigo, null, null, null, true
    from ed where pg_catalog.strpos(private.busqueda_codigo(ed.codigo), v_codigo) > 0
    union all
    select ed.id, 3, 'DIRECCION',
           pg_catalog.concat_ws(', ', ed.direccion, pg_catalog.concat_ws(' ', ed.codigo_postal, ed.municipio)), null, null, null, true
    from ed
    where private.busqueda_coincide(pg_catalog.concat_ws(' ', ed.direccion, ed.codigo_postal, ed.municipio, ed.provincia), v_palabras)
       or pg_catalog.strpos(private.busqueda_codigo(ed.codigo_postal), v_codigo) = 1
    union all
    -- Suministros (RLS: solo con VER_SUMINISTRO en el edificio), también los de baja
    select s.id_edificio, 4, v.campo, v.valor, s.id, s.nombre, s.tipo, s.activo
    from public.suministros s
    join ed on ed.id = s.id_edificio
    left join public.suministros_electricidad se on se.id_suministro = s.id
    left join public.suministros_gas sg on sg.id_suministro = s.id
    left join public.suministros_agua sa on sa.id_suministro = s.id
    left join public.suministros_agua_incendios si on si.id_suministro = s.id
    cross join lateral (
      select distinct x.campo, x.valor
      from (values ('CUPS', coalesce(se.cups, sg.cups)),
                   ('CONTADOR', coalesce(se.contador, sg.contador, sa.contador, si.contador)),
                   ('CONTRATO', s.numero_contrato),
                   ('CONTRATO', coalesce(sa.contrato, si.contrato))) x(campo, valor)
      where x.valor is not null
    ) v
    where pg_catalog.strpos(private.busqueda_codigo(v.valor), v_codigo) > 0
    union all
    -- Equipos de medida por número de serie
    select r.id_edificio, 5, 'NUMERO_SERIE', d.numero_serie, null, d.nombre, null, d.activo
    from public.dispositivos d
    join lateral (select private.edificio_de_recinto(d.id_recinto) as id_edificio) r on true
    join ed on ed.id = r.id_edificio
    where d.numero_serie is not null
      and pg_catalog.strpos(private.busqueda_codigo(d.numero_serie), v_codigo) > 0
  ),
  unicas as (
    select distinct on (id_edificio, campo, valor, id_suministro) *
    from coin
    order by id_edificio, campo, valor, id_suministro, orden
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id_edificio', g.id_edificio, 'coincidencias', g.lista)
                                        order by g.nombre), '[]'::jsonb)
  into v_res
  from (
    select u.id_edificio, min(ed.nombre) as nombre,
           pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
             'campo', u.campo, 'valor', u.valor, 'id_suministro', u.id_suministro, 'suministro', u.suministro,
             'tipo', u.tipo, 'activo', u.activo) order by u.orden, u.activo desc, u.valor) as lista
    from unicas u join ed on ed.id = u.id_edificio
    group by u.id_edificio
    limit 200
  ) g;
  return v_res;
end;
$$;

comment on function public.buscar_ambito(text, uuid, text) is
  'Edificios del ámbito que coinciden con el texto (nombre, código, dirección, CUPS, contador, contrato o póliza, '
  'número de serie de equipos) y el motivo de cada coincidencia. Con los permisos del usuario (RLS).';

revoke all on function private.busqueda_codigo(text) from public, anon;
revoke all on function private.busqueda_texto(text) from public, anon;
revoke all on function private.busqueda_coincide(text, text[]) from public, anon;
revoke all on function public.buscar_ambito(text, uuid, text) from public, anon;
grant execute on function private.busqueda_codigo(text) to authenticated, service_role;
grant execute on function private.busqueda_texto(text) to authenticated, service_role;
grant execute on function private.busqueda_coincide(text, text[]) to authenticated, service_role;
grant execute on function public.buscar_ambito(text, uuid, text) to authenticated, service_role;

commit;
