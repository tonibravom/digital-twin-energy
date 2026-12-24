-- =========================================================
-- 069 · Varias áreas a la vez en la pantalla del cliente (D72, 24/12/2026)
--
-- El filtro de áreas pasa a ser un desplegable con casillas: se pueden elegir varias áreas (y «sin área»)
-- a la vez. Para no cambiar la firma de todas las funciones de las pantallas de ámbito (KPIs, lista, mapa,
-- indicadores, alarmas, búsqueda…), se añade el nivel SELECCION a edificios_de_ambito: la pantalla guarda
-- la lista de áreas elegidas (crear_seleccion_areas) y pasa su id como p_id.
--  · Cada usuario solo usa sus propias selecciones; el acceso de siempre (edificios_accesibles) sigue
--    filtrando: una selección nunca da acceso a nada que el usuario no vea ya.
--  · Son datos de trabajo, no configuración: se reutiliza la misma selección y se borran las de más de
--    30 días sin uso (excepción a la regla de no borrar, como la retención de lecturas).
--  · El mismo mecanismo servirá para «comparar edificios» y grupos guardados (pendiente).
-- =========================================================
begin;

create table if not exists public.selecciones_ambito (
  id uuid primary key default gen_random_uuid(),
  id_usuario uuid not null references public.usuarios(id),
  id_cliente uuid not null references public.clientes(id),
  areas uuid[] not null default '{}',
  sin_area boolean not null default false,
  created_at timestamptz not null default pg_catalog.now(),
  ultimo_uso timestamptz not null default pg_catalog.now()
);
create index if not exists ix_selecciones_ambito_usuario on public.selecciones_ambito (id_usuario, id_cliente);
alter table public.selecciones_ambito enable row level security;
drop policy if exists selecciones_ambito_select on public.selecciones_ambito;
create policy selecciones_ambito_select on public.selecciones_ambito for select to authenticated
using (id_usuario = (select private.usuario_actual()));
grant select on public.selecciones_ambito to authenticated;
comment on table public.selecciones_ambito is
  'D72: áreas elegidas a la vez en la pantalla del cliente (nivel SELECCION de edificios_de_ambito). Datos de trabajo.';

-- Guarda (o reutiliza) la selección del usuario y devuelve su id
create or replace function public.crear_seleccion_areas(p_id_cliente uuid, p_areas uuid[], p_sin_area boolean default false)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_yo uuid := private.usuario_actual();
  v_areas uuid[] := (select coalesce(pg_catalog.array_agg(distinct x order by x), '{}') from pg_catalog.unnest(coalesce(p_areas, '{}')) x);
  v_id uuid;
begin
  if v_yo is null or not private.usuario_tiene_acceso_cliente(p_id_cliente) then
    raise exception 'Sin acceso a este cliente' using errcode = '42501';
  end if;
  if exists (select 1 from pg_catalog.unnest(v_areas) x
             where not exists (select 1 from public.areas_cliente a where a.id = x and a.id_cliente = p_id_cliente and a.activo)
                or x not in (select private.areas_accesibles())) then
    raise exception 'Alguna área no es de este cliente o no tiene acceso a ella' using errcode = '42501';
  end if;
  if pg_catalog.cardinality(v_areas) = 0 and not coalesce(p_sin_area, false) then
    raise exception 'Elija al menos un área' using errcode = '22023';
  end if;

  delete from public.selecciones_ambito where id_usuario = v_yo and ultimo_uso < pg_catalog.now() - interval '30 days';

  select id into v_id from public.selecciones_ambito
  where id_usuario = v_yo and id_cliente = p_id_cliente and areas = v_areas and sin_area = coalesce(p_sin_area, false)
  limit 1;
  if v_id is null then
    insert into public.selecciones_ambito (id_usuario, id_cliente, areas, sin_area)
    values (v_yo, p_id_cliente, v_areas, coalesce(p_sin_area, false)) returning id into v_id;
  else
    update public.selecciones_ambito set ultimo_uso = pg_catalog.now() where id = v_id;
  end if;
  return v_id;
end;
$$;
revoke all on function public.crear_seleccion_areas(uuid, uuid[], boolean) from public, anon;
grant execute on function public.crear_seleccion_areas(uuid, uuid[], boolean) to authenticated;

-- Nivel SELECCION: los edificios del cliente de las áreas elegidas (y los sin área, si se eligió)
create or replace function public.edificios_de_ambito(p_nivel text, p_id uuid default null)
returns setof uuid
language sql
stable
set search_path = ''
as $$
  select e.id
  from public.edificios e
  where e.activo
    -- Sin sesión de usuario (API con service_role): todos los edificios.
    and (auth.uid() is null or e.id in (select private.edificios_accesibles()))
    and case pg_catalog.upper(p_nivel)
          when 'PLATAFORMA' then true
          when 'PARTNER' then exists (
            select 1 from public.proveedores_edificios pe
            where pe.id_edificio = e.id and pe.id_proveedor = p_id and pe.activo)
          when 'CLIENTE' then e.id_cliente = p_id
          when 'EDIFICIO' then e.id = p_id
          -- D71: un área, los edificios del cliente sin área, o todo el cliente agrupado por áreas
          when 'AREA' then e.id_area = p_id
          when 'SIN_AREA' then e.id_cliente = p_id and e.id_area is null
          when 'AREAS' then e.id_cliente = p_id
          -- D72: varias áreas a la vez (selección del propio usuario)
          when 'SELECCION' then exists (
            select 1 from public.selecciones_ambito s
            where s.id = p_id and e.id_cliente = s.id_cliente
              and (auth.uid() is null or s.id_usuario = private.usuario_actual())
              and (e.id_area = any (s.areas) or (s.sin_area and e.id_area is null)))
          else false
        end;
$$;
revoke all on function public.edificios_de_ambito(text, uuid) from public, anon;
grant execute on function public.edificios_de_ambito(text, uuid) to authenticated, service_role;

commit;
