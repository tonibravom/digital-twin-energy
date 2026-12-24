-- =========================================================
-- 068 · Áreas del cliente (D71, 24/12/2026)
--
-- Dentro de un cliente (un ayuntamiento, una cadena hotelera, un grupo sanitario) hay departamentos,
-- áreas o zonas cuyos trabajadores no tienen relación entre sí. Se añade un agrupador de edificios:
--  · Un solo nivel (la columna id_area_padre queda preparada para subáreas, sin usarse).
--  · Un edificio está como mucho en UN área (las sumas por área nunca cuentan dos veces un edificio).
--    Puede no tener área: entonces solo lo ven quienes ven todo el cliente o lo tienen asignado.
--  · Cada cliente puede llamarlas a su manera (nombre_area / nombre_areas: «Departamento», «Marca»…).
--  · Las crea el Partner y asigna cada edificio a su área (configuración del edificio).
-- Alcance de los usuarios del cliente (rol = qué puede hacer; alcance = sobre qué edificios):
--    MASTER        todo el cliente, también los edificios que se añadan
--    AREAS (nuevo) los edificios de sus áreas, también los que se añadan a ellas
--    RESTRINGIDO   edificios concretos (p. ej. la directora de un solo centro)
-- Toda la seguridad pasa por usuario_tiene_acceso_cliente / usuario_tiene_acceso_edificio: se amplían
-- con las áreas y el resto (RLS, KPIs, mapa, alarmas, emails, informes) lo hereda.
-- Pantallas de ámbito: niveles nuevos de edificios_de_ambito — AREA (un área), SIN_AREA (los
-- edificios del cliente sin área) y AREAS (todo el cliente; kpis_lista lo agrupa por áreas).
-- Informes: semanal y mensual automáticos también por área, con sus destinatarios.
-- =========================================================
begin;

-- 1. Áreas
alter table public.clientes
  add column if not exists nombre_area varchar(40) not null default 'Área',
  add column if not exists nombre_areas varchar(40) not null default 'Áreas';
comment on column public.clientes.nombre_area is 'D71: cómo llama este cliente a sus áreas (Área, Departamento, Marca, Zona…), en singular.';

create table if not exists public.areas_cliente (
  id uuid primary key default gen_random_uuid(),
  id_cliente uuid not null references public.clientes(id),
  id_area_padre uuid references public.areas_cliente(id),
  codigo varchar(30) not null,
  nombre varchar(120) not null,
  descripcion text,
  activo boolean not null default true,
  fecha_alta date not null default current_date,
  fecha_baja date,
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint areas_cliente_un_nivel_ck check (id_area_padre is null),   -- BASIC: un solo nivel
  constraint areas_cliente_baja_ck check ((activo and fecha_baja is null) or (not activo and fecha_baja is not null))
);
create unique index if not exists ux_areas_cliente_codigo on public.areas_cliente (id_cliente, pg_catalog.upper(codigo)) where activo;
create unique index if not exists ux_areas_cliente_nombre on public.areas_cliente (id_cliente, pg_catalog.lower(nombre)) where activo;
alter table public.areas_cliente enable row level security;
drop trigger if exists trg_set_updated_at on public.areas_cliente;
create trigger trg_set_updated_at before update on public.areas_cliente for each row execute function public.set_updated_at();
drop trigger if exists trg_auditoria on public.areas_cliente;
create trigger trg_auditoria after insert or update or delete on public.areas_cliente
  for each row execute function public.auditar_cambio();

alter table public.edificios add column if not exists id_area uuid references public.areas_cliente(id);
create index if not exists ix_edificios_area on public.edificios (id_area) where id_area is not null;
comment on column public.edificios.id_area is 'D71: área del cliente a la que pertenece (como mucho una).';

-- El área es del mismo cliente que el edificio y está activa
create or replace function public.validar_area_edificio()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.id_area is not null and not exists (
    select 1 from public.areas_cliente a where a.id = new.id_area and a.id_cliente = new.id_cliente and a.activo) then
    raise exception 'El área no existe, está dada de baja o es de otro cliente' using errcode = '23514';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_validar_area_edificio on public.edificios;
create trigger trg_validar_area_edificio before insert or update of id_area, id_cliente on public.edificios
  for each row execute function public.validar_area_edificio();

-- 2. Usuarios con alcance por áreas
alter table public.usuarios_clientes drop constraint if exists usuarios_clientes_tipo_alcance_check;
do $$
declare c text;
begin
  for c in select conname from pg_catalog.pg_constraint
           where conrelid = 'public.usuarios_clientes'::regclass and contype = 'c'
             and pg_catalog.pg_get_constraintdef(oid) like '%tipo_alcance%' loop
    execute pg_catalog.format('alter table public.usuarios_clientes drop constraint %I', c);
  end loop;
end;
$$;
alter table public.usuarios_clientes add constraint usuarios_clientes_tipo_alcance_check
  check (tipo_alcance in ('MASTER', 'AREAS', 'RESTRINGIDO'));

create table if not exists public.usuarios_areas (
  id uuid primary key default gen_random_uuid(),
  id_usuario uuid not null references public.usuarios(id),
  id_area uuid not null references public.areas_cliente(id),
  activo boolean not null default true,
  fecha_inicio date not null default current_date,
  fecha_fin date,
  created_at timestamptz not null default pg_catalog.now(),
  constraint usuarios_areas_fechas_ck check (fecha_fin is null or fecha_fin >= fecha_inicio)
);
create unique index if not exists ux_usuarios_areas_activa on public.usuarios_areas (id_usuario, id_area) where activo;
create index if not exists ix_usuarios_areas_area on public.usuarios_areas (id_area) where activo;
alter table public.usuarios_areas enable row level security;
drop trigger if exists trg_auditoria on public.usuarios_areas;
create trigger trg_auditoria after insert or update or delete on public.usuarios_areas
  for each row execute function public.auditar_cambio();

-- Un usuario solo puede tener áreas de un cliente al que está asignado
create or replace function public.validar_usuario_area()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.activo and not exists (
    select 1 from public.areas_cliente a
    join public.usuarios_clientes uc on uc.id_cliente = a.id_cliente and uc.id_usuario = new.id_usuario and uc.activo
    where a.id = new.id_area and a.activo) then
    raise exception 'El área no es de un cliente del usuario o está dada de baja' using errcode = '23514';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_validar_usuario_area on public.usuarios_areas;
create trigger trg_validar_usuario_area before insert or update on public.usuarios_areas
  for each row execute function public.validar_usuario_area();

-- 3. Acceso (se amplían las comprobaciones de 013 y 017)
create or replace function private.usuario_tiene_acceso_cliente(
  p_id_cliente uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    private.usuario_tiene_rol('ADMIN_SAAS')
    or exists (
      select 1
      from public.usuarios_clientes uc
      where uc.id_usuario = private.usuario_actual()
        and uc.id_cliente = p_id_cliente
        and uc.activo
        and uc.fecha_inicio <= current_date
        and (uc.fecha_fin is null or uc.fecha_fin >= current_date)
        and (
          uc.tipo_alcance = 'MASTER'
          -- D71: alcance por áreas del cliente
          or (uc.tipo_alcance = 'AREAS' and exists (
            select 1
            from public.usuarios_areas ua
            join public.areas_cliente a on a.id = ua.id_area
            where ua.id_usuario = uc.id_usuario
              and a.id_cliente = uc.id_cliente
              and a.activo
              and ua.activo
              and ua.fecha_inicio <= current_date
              and (ua.fecha_fin is null or ua.fecha_fin >= current_date)
          ))
          or exists (
            select 1
            from public.usuarios_edificios ue
            join public.edificios e
              on e.id = ue.id_edificio
            where ue.id_usuario = uc.id_usuario
              and e.id_cliente = uc.id_cliente
              and ue.activo
              and ue.fecha_inicio <= current_date
              and (ue.fecha_fin is null or ue.fecha_fin >= current_date)
          )
        )
    )
    or exists (
      select 1
      from public.usuarios_partners up
      join public.proveedores_clientes pc
        on pc.id_proveedor = up.id_proveedor
      join public.proveedores p
        on p.id = up.id_proveedor
      where up.id_usuario = private.usuario_actual()
        and up.activo
        and up.fecha_inicio <= current_date
        and (up.fecha_fin is null or up.fecha_fin >= current_date)
        and p.activo
        and p.fecha_baja is null
        and pc.id_cliente = p_id_cliente
        and pc.activo
        and pc.fecha_inicio <= current_date
        and (pc.fecha_fin is null or pc.fecha_fin >= current_date)
        and (
          up.tipo_alcance = 'MASTER'
          or exists (
            select 1
            from public.proveedores_edificios pe
            join public.edificios e
              on e.id = pe.id_edificio
            join public.usuarios_edificios ue
              on ue.id_edificio = e.id
             and ue.id_usuario = up.id_usuario
            where pe.id_proveedor = up.id_proveedor
              and e.id_cliente = p_id_cliente
              and pe.activo
              and pe.fecha_inicio <= current_date
              and (pe.fecha_fin is null or pe.fecha_fin >= current_date)
              and ue.activo
              and ue.fecha_inicio <= current_date
              and (ue.fecha_fin is null or ue.fecha_fin >= current_date)
          )
        )
    );
$$;

create or replace function private.usuario_tiene_acceso_edificio(
  p_id_edificio uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    private.usuario_tiene_rol('ADMIN_SAAS')

    or exists (
      select 1
      from public.edificios e
      join public.usuarios_clientes uc
        on uc.id_cliente = e.id_cliente
       and uc.id_usuario = private.usuario_actual()
      where e.id = p_id_edificio
        and uc.activo
        and uc.fecha_inicio <= current_date
        and (uc.fecha_fin is null or uc.fecha_fin >= current_date)
        and (
          uc.tipo_alcance = 'MASTER'
          -- D71: alcance por áreas: los edificios de sus áreas, también los que se añadan
          or (uc.tipo_alcance = 'AREAS' and e.id_area is not null and exists (
            select 1
            from public.usuarios_areas ua
            where ua.id_usuario = uc.id_usuario
              and ua.id_area = e.id_area
              and ua.activo
              and ua.fecha_inicio <= current_date
              and (ua.fecha_fin is null or ua.fecha_fin >= current_date)
          ))
          or exists (
            select 1
            from public.usuarios_edificios ue
            where ue.id_usuario = uc.id_usuario
              and ue.id_edificio = e.id
              and ue.activo
              and ue.fecha_inicio <= current_date
              and (ue.fecha_fin is null or ue.fecha_fin >= current_date)
          )
        )
    )

    or exists (
      select 1
      from public.usuarios_edificios ue
      where ue.id_usuario = private.usuario_actual()
        and ue.id_edificio = p_id_edificio
        and ue.activo
        and ue.fecha_inicio <= current_date
        and (ue.fecha_fin is null or ue.fecha_fin >= current_date)
        and exists (
          select 1
          from public.usuarios u
          where u.id = ue.id_usuario
            and u.activo
            and u.fecha_baja is null
            and u.fecha_alta <= current_date
        )
    )

    or exists (
      select 1
      from public.usuarios_partners up
      join public.proveedores_edificios pe
        on pe.id_proveedor = up.id_proveedor
       and pe.id_edificio = p_id_edificio
      join public.proveedores_clientes pc
        on pc.id_proveedor = up.id_proveedor
      join public.edificios e
        on e.id = pe.id_edificio
       and e.id_cliente = pc.id_cliente
      join public.proveedores p
        on p.id = up.id_proveedor
      where up.id_usuario = private.usuario_actual()
        and up.activo
        and up.fecha_inicio <= current_date
        and (up.fecha_fin is null or up.fecha_fin >= current_date)
        and p.activo
        and p.fecha_baja is null
        and pe.activo
        and pe.fecha_inicio <= current_date
        and (pe.fecha_fin is null or pe.fecha_fin >= current_date)
        and pc.activo
        and pc.fecha_inicio <= current_date
        and (pc.fecha_fin is null or pc.fecha_fin >= current_date)
        and (
          up.tipo_alcance = 'MASTER'
          or exists (
            select 1
            from public.usuarios_edificios ue
            where ue.id_usuario = up.id_usuario
              and ue.id_edificio = p_id_edificio
              and ue.activo
              and ue.fecha_inicio <= current_date
              and (ue.fecha_fin is null or ue.fecha_fin >= current_date)
          )
        )
    );
$$;

create or replace function private.usuario_alcanza_edificio(
  p_id_usuario uuid,
  p_id_edificio uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.usuarios u
    join public.roles r on r.id = u.id_rol
    where u.id = p_id_usuario and u.activo and r.codigo = 'ADMIN_SAAS'
  )
  or exists (
    select 1 from public.usuarios_edificios ue
    where ue.id_usuario = p_id_usuario and ue.id_edificio = p_id_edificio and ue.activo
  )
  or exists (
    select 1 from public.usuarios_clientes uc
    join public.edificios e on e.id_cliente = uc.id_cliente
    where uc.id_usuario = p_id_usuario and e.id = p_id_edificio
      and uc.activo and uc.tipo_alcance = 'MASTER'
  )
  -- D71: usuarios de cliente con alcance por áreas
  or exists (
    select 1 from public.usuarios_clientes uc
    join public.edificios e on e.id_cliente = uc.id_cliente
    join public.usuarios_areas ua on ua.id_usuario = uc.id_usuario and ua.id_area = e.id_area and ua.activo
    where uc.id_usuario = p_id_usuario and e.id = p_id_edificio
      and uc.activo and uc.tipo_alcance = 'AREAS'
  )
  or exists (
    select 1 from public.usuarios_partners up
    join public.proveedores_edificios pe on pe.id_proveedor = up.id_proveedor
    where up.id_usuario = p_id_usuario and pe.id_edificio = p_id_edificio
      and up.activo and pe.activo and up.tipo_alcance = 'MASTER'
  );
$$;


-- ¿Ve el usuario actual TODO el cliente? Administrador, Partner del cliente o usuario del cliente MASTER.
-- (Un usuario de áreas o de edificios concretos ve solo una parte.)
create or replace function private.usuario_ve_todo_cliente(p_id_cliente uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.usuario_tiene_acceso_cliente(p_id_cliente)
     and not exists (
       select 1 from public.usuarios_clientes uc
       where uc.id_usuario = private.usuario_actual() and uc.id_cliente = p_id_cliente
         and uc.activo and uc.tipo_alcance <> 'MASTER');
$$;

-- Áreas que ve el usuario: todas las de los clientes que ve enteros, las suyas y las de sus edificios
create or replace function private.areas_accesibles()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select a.id from public.areas_cliente a
  where a.activo and (
    private.usuario_ve_todo_cliente(a.id_cliente)
    or exists (select 1 from public.usuarios_areas ua
               where ua.id_usuario = private.usuario_actual() and ua.id_area = a.id and ua.activo)
    or exists (select 1 from public.edificios e
               where e.id_area = a.id and e.id in (select private.edificios_accesibles())));
$$;

create or replace function private.usuario_visible(p_id_usuario uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    p_id_usuario = private.usuario_actual()
    or private.usuario_tiene_rol('ADMIN_SAAS')
    or (
      private.usuario_tiene_permiso('VER_USUARIOS')
      and (
        exists (
          select 1 from public.usuarios_partners up_obj
          join public.usuarios_partners up_yo
            on up_yo.id_proveedor = up_obj.id_proveedor
           and up_yo.id_usuario = private.usuario_actual()
           and up_yo.activo and up_yo.tipo_alcance = 'MASTER'
          where up_obj.id_usuario = p_id_usuario and up_obj.activo
        )
        -- D71: los usuarios de todo un cliente solo los ve quien ve todo el cliente;
        -- quien tiene áreas, los de sus áreas
        or exists (
          select 1 from public.usuarios_clientes uc
          where uc.id_usuario = p_id_usuario and uc.activo
            and private.usuario_ve_todo_cliente(uc.id_cliente)
        )
        or exists (
          select 1 from public.usuarios_areas ua
          where ua.id_usuario = p_id_usuario and ua.activo
            and ua.id_area in (select private.areas_accesibles())
        )
        or exists (
          select 1 from public.usuarios_edificios ue
          where ue.id_usuario = p_id_usuario and ue.activo
            and private.usuario_tiene_acceso_edificio(ue.id_edificio)
        )
      )
    );
$$;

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
          -- D71: un área, los edificios del cliente sin área, o todo el cliente agrupado por áreas
          when 'AREA' then e.id_area = p_id
          when 'SIN_AREA' then e.id_cliente = p_id and e.id_area is null
          when 'AREAS' then e.id_cliente = p_id
          when 'EDIFICIO' then e.id = p_id
          else false
        end;
$$;

create or replace function public.kpis_lista(
  p_nivel text,
  p_id uuid default null,
  p_fecha date default current_date
)
returns table (
  id uuid,
  energia_kwh double precision,
  tco2 double precision,
  agua_m3 double precision,
  renovable_kwh double precision,
  variacion_energia_pct numeric,
  variacion_tco2_pct numeric,
  variacion_agua_pct numeric,
  variacion_renovable_pct numeric
)
language sql
stable
set search_path = ''
as $$
  with
  periodos as (
    select pg_catalog.date_trunc('year', p_fecha)::date as desde, p_fecha as hasta,
           (pg_catalog.date_trunc('year', p_fecha) - interval '1 year')::date as desde_ant,
           (p_fecha - interval '1 year')::date as hasta_ant
  ),
  -- elemento de la lista al que pertenece cada edificio del ámbito
  pertenencia as (
    select e.id as id_edificio,
           case pg_catalog.upper(p_nivel)
             when 'PLATAFORMA' then (select pe.id_proveedor from public.proveedores_edificios pe
                                     where pe.id_edificio = e.id and pe.activo limit 1)
             when 'PARTNER' then e.id_cliente
             -- D71: comparar áreas (los edificios sin área, juntos con el id 0)
             when 'AREAS' then coalesce(e.id_area, '00000000-0000-0000-0000-000000000000'::uuid)
             else e.id
           end as id_elemento
    from public.edificios e
    where e.id in (select public.edificios_de_ambito(p_nivel, p_id))
  ),
  datos as (
    select pt.id_elemento, r.id_edificio, r.indicador, r.valor, r.fecha,
           (r.fecha between p.desde and p.hasta) as actual,
           case r.indicador
             when 'CONSUMO_ELECTRICIDAD' then r.valor * coalesce(public.factor_co2('FACTOR_CO2_ELECTRICIDAD', r.fecha), 0)
             when 'CONSUMO_GAS'          then r.valor * coalesce(public.factor_co2('FACTOR_CO2_GAS', r.fecha), 0)
           end as kg_co2
    from public.resumenes_diarios r
    join pertenencia pt on pt.id_edificio = r.id_edificio
    cross join periodos p
    where r.fecha between p.desde and p.hasta or r.fecha between p.desde_ant and p.hasta_ant
  ),
  comparables as (
    select id_edificio from datos group by id_edificio
    having bool_or(actual) and bool_or(not actual)
  ),
  -- Por edificio y periodo. Energía consumida (decisión 21/10/2026) =
  -- electricidad importada + gas + renovable consumida, donde
  -- renovable consumida = (FV + eólica − exportada) + térmicas.
  por_edificio as (
    select x.*,
           greatest(x.ren_electrica - x.exportada, 0) + x.ren_termica as renovable_consumida,
           x.electricidad + x.gas + greatest(x.ren_electrica - x.exportada, 0) + x.ren_termica as energia
    from (
      select d.id_edificio, d.actual,
        coalesce(sum(d.valor) filter (where d.indicador = 'CONSUMO_ELECTRICIDAD'), 0) as electricidad,
        coalesce(sum(d.valor) filter (where d.indicador = 'CONSUMO_GAS'), 0) as gas,
        coalesce(sum(d.valor) filter (where d.indicador = 'CONSUMO_AGUA'), 0) as agua,
        coalesce(sum(d.valor) filter (where d.indicador = 'ELECTRICIDAD_EXPORTADA'), 0) as exportada,
        coalesce(sum(d.valor) filter (where d.indicador in ('GENERACION_FOTOVOLTAICA', 'GENERACION_EOLICA')), 0) as ren_electrica,
        coalesce(sum(d.valor) filter (where d.indicador in ('GENERACION_SOLAR_TERMICA', 'GENERACION_GEOTERMIA', 'GENERACION_BIOMASA')), 0) as ren_termica,
        coalesce(sum(d.valor) filter (where d.indicador = 'GENERACION_FOTOVOLTAICA'), 0) as fotovoltaica,
        coalesce(sum(d.valor) filter (where d.indicador = 'GENERACION_EOLICA'), 0) as eolica,
        coalesce(sum(d.valor) filter (where d.indicador = 'GENERACION_SOLAR_TERMICA'), 0) as solar_termica,
        coalesce(sum(d.valor) filter (where d.indicador = 'GENERACION_GEOTERMIA'), 0) as geotermia,
        coalesce(sum(d.valor) filter (where d.indicador = 'GENERACION_BIOMASA'), 0) as biomasa,
        coalesce(sum(d.kg_co2), 0) / 1000.0 as tco2
      from datos d
      group by d.id_edificio, d.actual
    ) x
  ),
  agregado as (
    select pt.id_elemento,
      sum(pe.energia) filter (where pe.actual) as energia,
      sum(pe.tco2) filter (where pe.actual) as tco2,
      sum(pe.agua) filter (where pe.actual) as agua,
      sum(pe.ren_electrica + pe.ren_termica) filter (where pe.actual) as renovable,
      sum(pe.energia) filter (where pe.actual and pe.id_edificio in (select id_edificio from comparables)) as energia_act_comp,
      sum(pe.energia) filter (where not pe.actual and pe.id_edificio in (select id_edificio from comparables)) as energia_ant_comp,
      sum(pe.tco2) filter (where pe.actual and pe.id_edificio in (select id_edificio from comparables)) as tco2_act_comp,
      sum(pe.tco2) filter (where not pe.actual and pe.id_edificio in (select id_edificio from comparables)) as tco2_ant_comp,
      sum(pe.agua) filter (where pe.actual and pe.id_edificio in (select id_edificio from comparables)) as agua_act_comp,
      sum(pe.agua) filter (where not pe.actual and pe.id_edificio in (select id_edificio from comparables)) as agua_ant_comp,
      sum(pe.ren_electrica + pe.ren_termica) filter (where pe.actual and pe.id_edificio in (select id_edificio from comparables)) as ren_act_comp,
      sum(pe.ren_electrica + pe.ren_termica) filter (where not pe.actual and pe.id_edificio in (select id_edificio from comparables)) as ren_ant_comp
    from por_edificio pe
    join pertenencia pt on pt.id_edificio = pe.id_edificio
    group by pt.id_elemento
  )
  select x.id_elemento,
         coalesce(a.energia, 0), coalesce(a.tco2, 0), coalesce(a.agua, 0), coalesce(a.renovable, 0),
         private.variacion_pct(a.energia_act_comp, a.energia_ant_comp),
         private.variacion_pct(a.tco2_act_comp, a.tco2_ant_comp),
         private.variacion_pct(a.agua_act_comp, a.agua_ant_comp),
         private.variacion_pct(a.ren_act_comp, a.ren_ant_comp)
  from (select distinct id_elemento from pertenencia where id_elemento is not null) x
  left join agregado a on a.id_elemento = x.id_elemento;
$$;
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
                   where e.id_cliente = c.id and e.activo and e.municipio is not null),
    -- D71: áreas del cliente (las que ve el usuario) con su número de edificios
    'nombre_area', c.nombre_area, 'nombre_areas', c.nombre_areas,
    'areas', (select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('nombre', a.nombre, 'codigo', a.codigo,
                'edificios', (select count(*) from public.edificios e where e.id_area = a.id and e.activo)) order by a.nombre)
              from public.areas_cliente a where a.id_cliente = c.id and a.activo))
  from public.clientes c
  where c.id = p_id_cliente;
$$;

drop policy if exists areas_cliente_select on public.areas_cliente;
create policy areas_cliente_select on public.areas_cliente for select to authenticated
using (id in (select private.areas_accesibles()));
grant select on public.areas_cliente to authenticated;

drop policy if exists usuarios_areas_select on public.usuarios_areas;
create policy usuarios_areas_select on public.usuarios_areas for select to authenticated
using (private.usuario_visible(id_usuario)
       and (id_usuario = private.usuario_actual() or id_area in (select private.areas_accesibles())));
grant select on public.usuarios_areas to authenticated;
-- Sin políticas de escritura: las áreas, con las funciones de abajo; los usuarios, desde la API

-- 4. Áreas del cliente para la pantalla: las que ve el usuario, si ve todo el cliente y cómo se llaman
create or replace function public.areas_de_cliente(p_id_cliente uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_todo boolean;
begin
  if not private.usuario_tiene_acceso_cliente(p_id_cliente) then
    raise exception 'Sin acceso a este cliente' using errcode = '42501';
  end if;
  v_todo := private.usuario_ve_todo_cliente(p_id_cliente);
  return (
    select pg_catalog.jsonb_build_object(
      'nombre_area', c.nombre_area, 'nombre_areas', c.nombre_areas, 've_todo', v_todo,
      'areas', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id', a.id, 'codigo', a.codigo, 'nombre', a.nombre,
                 'edificios', (select count(*) from public.edificios e where e.id_area = a.id and e.activo
                               and e.id in (select private.edificios_accesibles())))
               order by a.nombre)
        from public.areas_cliente a
        where a.id_cliente = c.id and a.activo and a.id in (select private.areas_accesibles())), '[]'::jsonb),
      'sin_area', case when v_todo then (select count(*) from public.edificios e
                                         where e.id_cliente = c.id and e.activo and e.id_area is null) end)
    from public.clientes c where c.id = p_id_cliente);
end;
$$;

-- 5. Gestión (el Partner: MODIFICAR_EDIFICIO sobre el cliente o el edificio)
create or replace function public.guardar_area_cliente(p_id_cliente uuid, p_codigo text, p_nombre text,
                                                       p_descripcion text default null, p_id uuid default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para configurar las áreas de este cliente' using errcode = '42501';
  end if;
  if coalesce(pg_catalog.btrim(p_codigo), '') = '' or coalesce(pg_catalog.btrim(p_nombre), '') = '' then
    raise exception 'El código y el nombre son obligatorios' using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.areas_cliente (id_cliente, codigo, nombre, descripcion)
    values (p_id_cliente, pg_catalog.upper(pg_catalog.btrim(p_codigo)), pg_catalog.btrim(p_nombre), nullif(pg_catalog.btrim(p_descripcion), ''))
    returning id into v_id;
  else
    update public.areas_cliente
       set codigo = pg_catalog.upper(pg_catalog.btrim(p_codigo)), nombre = pg_catalog.btrim(p_nombre),
           descripcion = nullif(pg_catalog.btrim(p_descripcion), '')
     where id = p_id and id_cliente = p_id_cliente and activo
    returning id into v_id;
    if v_id is null then
      raise exception 'El área no existe o es de otro cliente' using errcode = '22023';
    end if;
  end if;
  return v_id;
end;
$$;

-- Dar de baja un área: sus edificios quedan sin área. No se puede si hay usuarios que solo la tienen a ella
-- (se quedarían sin acceso): antes hay que cambiarles el alcance.
create or replace function public.retirar_area_cliente(p_id_area uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cliente uuid;
begin
  select id_cliente into v_cliente from public.areas_cliente where id = p_id_area and activo;
  if v_cliente is null or not private.usuario_puede_cliente(v_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Área inexistente o sin permiso' using errcode = '42501';
  end if;
  if exists (select 1 from public.usuarios_areas ua join public.usuarios u on u.id = ua.id_usuario and u.activo
             where ua.id_area = p_id_area and ua.activo) then
    raise exception 'Hay usuarios con acceso por esta área: cambie antes su alcance' using errcode = '23503';
  end if;
  update public.edificios set id_area = null where id_area = p_id_area;
  update public.areas_cliente set activo = false, fecha_baja = current_date where id = p_id_area;
end;
$$;

create or replace function public.asignar_area_edificio(p_id_edificio uuid, p_id_area uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.usuario_puede_edificio(p_id_edificio, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para modificar este edificio' using errcode = '42501';
  end if;
  update public.edificios set id_area = p_id_area where id = p_id_edificio;
end;
$$;

create or replace function public.nombrar_areas_cliente(p_id_cliente uuid, p_singular text, p_plural text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para configurar este cliente' using errcode = '42501';
  end if;
  if coalesce(pg_catalog.btrim(p_singular), '') = '' or coalesce(pg_catalog.btrim(p_plural), '') = '' then
    raise exception 'Indique el nombre en singular y en plural' using errcode = '22023';
  end if;
  update public.clientes set nombre_area = pg_catalog.btrim(p_singular), nombre_areas = pg_catalog.btrim(p_plural)
   where id = p_id_cliente;
end;
$$;

-- 6. Alta y edición de usuarios con alcance por áreas (cambia la firma: nuevo parámetro p_ids_areas)
drop function if exists public.validar_alta_usuario(text, text, uuid, text, uuid[], uuid[]);
drop function if exists public.registrar_usuario(uuid, uuid, text, text, text, text, text, uuid, text, uuid[], uuid[]);
drop function if exists public.modificar_usuario(uuid, uuid, text, text, text, text, text, uuid[], uuid[]);
drop function if exists private.comprobar_alta_usuario(uuid, text, uuid, text, uuid[], uuid[]);
create or replace function private.comprobar_alta_usuario(
  p_id_creador uuid,
  p_rol text,
  p_id_proveedor uuid,
  p_alcance text,
  p_ids_clientes uuid[],
  p_ids_edificios uuid[],
  p_ids_areas uuid[] default null
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_rol_creador text := private.rol_usuario(p_id_creador);
  v_es_partner_destino boolean := p_rol in ('ADMIN_PARTNER', 'TECNICO_PARTNER');
  v_clientes uuid[] := coalesce(p_ids_clientes, '{}');
  v_edificios uuid[] := coalesce(p_ids_edificios, '{}');
  v_areas uuid[] := coalesce(p_ids_areas, '{}');
begin
  if v_rol_creador is null or not private.usuario_con_permiso(p_id_creador, 'CREAR_USUARIO') then
    raise exception 'Sin permiso para dar de alta usuarios' using errcode = '42501';
  end if;

  if not exists (select 1 from public.roles where codigo = p_rol and activo) then
    raise exception 'Rol desconocido: %', p_rol;
  end if;

  if p_alcance not in ('MASTER', 'AREAS', 'RESTRINGIDO') then
    raise exception 'Alcance no válido: use MASTER, AREAS o RESTRINGIDO';
  end if;
  -- D71: áreas, solo para usuarios de cliente; al menos una y de sus clientes
  if p_alcance = 'AREAS' then
    if p_rol = 'ADMIN_SAAS' or v_es_partner_destino then
      raise exception 'El alcance por áreas es solo para usuarios de cliente';
    end if;
    if pg_catalog.cardinality(v_areas) = 0 then
      raise exception 'Un usuario por áreas necesita al menos un área';
    end if;
    if pg_catalog.cardinality(v_edificios) > 0 then
      raise exception 'Un usuario por áreas no lleva edificios concretos';
    end if;
    if exists (select 1 from pg_catalog.unnest(v_areas) x(id)
               where not exists (select 1 from public.areas_cliente a
                                 where a.id = x.id and a.activo and a.id_cliente = any (coalesce(p_ids_clientes, '{}')))) then
      raise exception 'Algún área no existe, está dada de baja o no es de los clientes indicados';
    end if;
  elsif pg_catalog.cardinality(v_areas) > 0 then
    raise exception 'Las áreas solo se indican para usuarios con alcance por áreas';
  end if;

  -- Coherencia de lo que se asigna según el rol
  if p_rol = 'ADMIN_SAAS' then
    if p_id_proveedor is not null or pg_catalog.cardinality(v_clientes) > 0 or pg_catalog.cardinality(v_edificios) > 0 then
      raise exception 'Un administrador de la plataforma no se asigna a Partners, clientes ni edificios';
    end if;
  elsif v_es_partner_destino then
    if p_id_proveedor is null or pg_catalog.cardinality(v_clientes) > 0 then
      raise exception 'Un usuario de Partner se asigna a un Partner (y, si es restringido, a edificios), no a clientes';
    end if;
    if not exists (select 1 from public.proveedores where id = p_id_proveedor and activo) then
      raise exception 'El Partner no existe o está dado de baja';
    end if;
  else
    if p_id_proveedor is not null or pg_catalog.cardinality(v_clientes) = 0 then
      raise exception 'Un usuario de cliente se asigna al menos a un cliente';
    end if;
    if exists (select 1 from pg_catalog.unnest(v_clientes) c(id)
               where not exists (select 1 from public.clientes cl where cl.id = c.id and cl.activo)) then
      raise exception 'Algún cliente no existe o está dado de baja';
    end if;
  end if;

  if p_alcance = 'RESTRINGIDO' and pg_catalog.cardinality(v_edificios) = 0 then
    raise exception 'Un usuario restringido necesita al menos un edificio';
  end if;
  if p_alcance = 'MASTER' and pg_catalog.cardinality(v_edificios) > 0 then
    raise exception 'Los edificios solo se indican para usuarios restringidos';
  end if;

  -- Edificios: de los clientes indicados (usuarios de cliente) o del Partner (usuarios de Partner)
  if exists (
    select 1 from pg_catalog.unnest(v_edificios) e(id)
    where not exists (
      select 1 from public.edificios ed
      where ed.id = e.id and ed.activo
        and ((not v_es_partner_destino and ed.id_cliente = any (v_clientes))
          or (v_es_partner_destino and exists (
                select 1 from public.proveedores_edificios pe
                where pe.id_edificio = ed.id and pe.id_proveedor = p_id_proveedor and pe.activo))))
  ) then
    raise exception 'Algún edificio no pertenece a los clientes o al Partner indicados';
  end if;

  -- Quién puede crear qué
  if v_rol_creador = 'ADMIN_SAAS' then
    return;
  end if;

  if v_rol_creador not in ('ADMIN_PARTNER', 'TECNICO_PARTNER') then
    raise exception 'Sin permiso para dar de alta usuarios' using errcode = '42501';
  end if;
  if p_rol = 'ADMIN_SAAS' then
    raise exception 'Solo el administrador de la plataforma crea administradores de la plataforma' using errcode = '42501';
  end if;
  if p_rol = 'ADMIN_PARTNER' and v_rol_creador <> 'ADMIN_PARTNER' then
    raise exception 'Un técnico no puede crear administradores del Partner' using errcode = '42501';
  end if;

  if v_es_partner_destino then
    if p_id_proveedor not in (select private.partners_de_usuario(p_id_creador)) then
      raise exception 'Solo puede crear usuarios de su propio Partner' using errcode = '42501';
    end if;
  else
    if exists (
      select 1 from pg_catalog.unnest(v_clientes) c(id)
      where not exists (
        select 1 from public.proveedores_clientes pc
        where pc.id_cliente = c.id and pc.activo
          and pc.id_proveedor in (select private.partners_de_usuario(p_id_creador)))
    ) then
      raise exception 'Algún cliente no pertenece a su Partner' using errcode = '42501';
    end if;
    if exists (
      select 1 from pg_catalog.unnest(v_edificios) e(id)
      where not exists (
        select 1 from public.proveedores_edificios pe
        where pe.id_edificio = e.id and pe.activo
          and pe.id_proveedor in (select private.partners_de_usuario(p_id_creador)))
    ) then
      raise exception 'Algún edificio no lo gestiona su Partner' using errcode = '42501';
    end if;
  end if;
end;
$$;

create or replace function public.validar_alta_usuario(
  p_email text,
  p_rol text,
  p_id_proveedor uuid default null,
  p_alcance text default 'MASTER',
  p_ids_clientes uuid[] default null,
  p_ids_edificios uuid[] default null,
  p_ids_areas uuid[] default null
)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_yo uuid := private.usuario_actual();
begin
  if v_yo is null then
    raise exception 'Sesión sin acceso completo (falta el código o el cambio de contraseña)' using errcode = '42501';
  end if;
  if exists (select 1 from public.usuarios where pg_catalog.lower(email) = pg_catalog.lower(pg_catalog.btrim(p_email))) then
    raise exception 'Ya existe un usuario con ese email' using errcode = '23505';
  end if;
  perform private.comprobar_alta_usuario(v_yo, p_rol, p_id_proveedor, p_alcance, p_ids_clientes, p_ids_edificios, p_ids_areas);
  return v_yo;
end;
$$;

create or replace function public.registrar_usuario(
  p_id_creador uuid,
  p_auth_user_id uuid,
  p_email text,
  p_nombre text,
  p_apellidos text,
  p_telefono text,
  p_rol text,
  p_id_proveedor uuid default null,
  p_alcance text default 'MASTER',
  p_ids_clientes uuid[] default null,
  p_ids_edificios uuid[] default null,
  p_ids_areas uuid[] default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  perform private.comprobar_alta_usuario(p_id_creador, p_rol, p_id_proveedor, p_alcance, p_ids_clientes, p_ids_edificios, p_ids_areas);

  insert into public.usuarios (auth_user_id, nombre, apellidos, email, telefono, id_rol, debe_cambiar_contrasena)
  select p_auth_user_id, pg_catalog.btrim(p_nombre), nullif(pg_catalog.btrim(p_apellidos), ''),
         pg_catalog.lower(pg_catalog.btrim(p_email)), nullif(pg_catalog.btrim(p_telefono), ''), r.id, true
  from public.roles r where r.codigo = p_rol
  returning id into v_id;

  if p_id_proveedor is not null then
    insert into public.usuarios_partners (id_usuario, id_proveedor, tipo_alcance)
    values (v_id, p_id_proveedor, p_alcance);
  end if;

  insert into public.usuarios_clientes (id_usuario, id_cliente, tipo_alcance)
  select v_id, c, p_alcance from pg_catalog.unnest(coalesce(p_ids_clientes, '{}')) c;

  insert into public.usuarios_edificios (id_usuario, id_edificio)
  select v_id, e from pg_catalog.unnest(coalesce(p_ids_edificios, '{}')) e;

  insert into public.usuarios_areas (id_usuario, id_area)
  select v_id, a from pg_catalog.unnest(coalesce(p_ids_areas, '{}')) a;

  return v_id;
end;
$$;

create or replace function public.modificar_usuario(
  p_id_creador uuid,
  p_id_usuario uuid,
  p_nombre text,
  p_apellidos text,
  p_telefono text,
  p_rol text default null,             -- null = no cambia
  p_alcance text default null,         -- null = asignaciones sin cambios
  p_ids_clientes uuid[] default null,
  p_ids_edificios uuid[] default null,
  p_ids_areas uuid[] default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_activo boolean;
  v_rol_actual text;
  v_rol text;
  v_tipo text;
  v_partner uuid;
  v_alcance text;
  v_clientes uuid[];
  v_edificios uuid[];
  v_areas uuid[];
begin
  select u.activo, r.codigo into v_activo, v_rol_actual
  from public.usuarios u join public.roles r on r.id = u.id_rol
  where u.id = p_id_usuario;
  if v_rol_actual is null then
    raise exception 'El usuario no existe';
  end if;
  if not v_activo then
    raise exception 'El usuario está dado de baja: reactívelo antes de modificarlo';
  end if;
  if not private.usuario_con_permiso(p_id_creador, 'MODIFICAR_USUARIO') then
    raise exception 'Sin permiso para modificar usuarios' using errcode = '42501';
  end if;
  if coalesce(pg_catalog.btrim(p_nombre), '') = '' then
    raise exception 'El nombre es obligatorio';
  end if;

  v_rol := coalesce(p_rol, v_rol_actual);
  v_tipo := private.tipo_rol(v_rol_actual);

  if p_id_creador = p_id_usuario then
    if v_rol <> v_rol_actual or p_alcance is not null then
      raise exception 'No puede cambiar su propio rol ni sus asignaciones' using errcode = '42501';
    end if;
  else
    if not private.puede_gestionar_usuario(p_id_creador, p_id_usuario) then
      raise exception 'Sin permiso para gestionar este usuario' using errcode = '42501';
    end if;
    if private.tipo_rol(v_rol) <> v_tipo then
      raise exception 'El rol solo puede cambiar dentro del mismo tipo de usuario: para otro tipo, dé de baja este usuario y cree uno nuevo';
    end if;

    -- Asignación resultante: la indicada o la actual
    if v_tipo = 'PARTNER' then
      select pg_catalog.min(up.id_proveedor::text)::uuid, pg_catalog.min(up.tipo_alcance)
        into v_partner, v_alcance
      from public.usuarios_partners up
      where up.id_usuario = p_id_usuario and up.activo;
      if (select count(*) from public.usuarios_partners
          where id_usuario = p_id_usuario and activo) > 1 then
        raise exception 'El usuario está asignado a varios Partners: no se puede editar desde aquí';
      end if;
    elsif v_tipo = 'CLIENTE' then
      select pg_catalog.array_agg(uc.id_cliente), pg_catalog.min(uc.tipo_alcance)
        into v_clientes, v_alcance
      from public.usuarios_clientes uc
      where uc.id_usuario = p_id_usuario and uc.activo;
    end if;
    v_alcance := coalesce(v_alcance, 'MASTER');
    select pg_catalog.array_agg(ue.id_edificio) into v_edificios
    from public.usuarios_edificios ue
    where ue.id_usuario = p_id_usuario and ue.activo;
    select pg_catalog.array_agg(ua.id_area) into v_areas
    from public.usuarios_areas ua
    where ua.id_usuario = p_id_usuario and ua.activo;

    if p_alcance is not null then
      v_alcance := p_alcance;
      v_edificios := case when p_alcance = 'RESTRINGIDO' then p_ids_edificios else null end;
      v_areas := case when p_alcance = 'AREAS' then p_ids_areas else null end;
      if v_tipo = 'CLIENTE' then
        v_clientes := p_ids_clientes;
      end if;
    end if;

    -- Las mismas reglas que el alta: lo que quien edita puede asignar
    perform private.comprobar_alta_usuario(
      p_id_creador, v_rol, v_partner,
      case when v_tipo = 'PLATAFORMA' then 'MASTER' else v_alcance end,
      v_clientes, v_edificios, v_areas);
  end if;

  update public.usuarios u
     set nombre = pg_catalog.btrim(p_nombre),
         apellidos = nullif(pg_catalog.btrim(p_apellidos), ''),
         telefono = nullif(pg_catalog.btrim(p_telefono), ''),
         id_rol = (select r.id from public.roles r where r.codigo = v_rol)
   where u.id = p_id_usuario;

  if p_alcance is not null and p_id_creador <> p_id_usuario and v_tipo <> 'PLATAFORMA' then
    if v_tipo = 'PARTNER' then
      update public.usuarios_partners set tipo_alcance = v_alcance
       where id_usuario = p_id_usuario and activo and tipo_alcance <> v_alcance;
    else
      update public.usuarios_clientes
         set activo = false, fecha_fin = greatest(current_date, fecha_inicio)
       where id_usuario = p_id_usuario and activo and not (id_cliente = any (v_clientes));
      update public.usuarios_clientes set tipo_alcance = v_alcance
       where id_usuario = p_id_usuario and activo and tipo_alcance <> v_alcance;
      insert into public.usuarios_clientes (id_usuario, id_cliente, tipo_alcance)
      select p_id_usuario, c, v_alcance
      from pg_catalog.unnest(v_clientes) c
      where not exists (select 1 from public.usuarios_clientes uc
                        where uc.id_usuario = p_id_usuario and uc.id_cliente = c and uc.activo);
    end if;

    update public.usuarios_edificios
       set activo = false, fecha_fin = greatest(current_date, fecha_inicio)
     where id_usuario = p_id_usuario and activo
       and not (id_edificio = any (coalesce(v_edificios, '{}')));
    insert into public.usuarios_edificios (id_usuario, id_edificio)
    select p_id_usuario, e
    from pg_catalog.unnest(coalesce(v_edificios, '{}')) e
    where not exists (select 1 from public.usuarios_edificios ue
                      where ue.id_usuario = p_id_usuario and ue.id_edificio = e and ue.activo);

    -- D71: áreas
    update public.usuarios_areas
       set activo = false, fecha_fin = greatest(current_date, fecha_inicio)
     where id_usuario = p_id_usuario and activo
       and not (id_area = any (coalesce(v_areas, '{}')));
    insert into public.usuarios_areas (id_usuario, id_area)
    select p_id_usuario, a
    from pg_catalog.unnest(coalesce(v_areas, '{}')) a
    where not exists (select 1 from public.usuarios_areas ua
                      where ua.id_usuario = p_id_usuario and ua.id_area = a and ua.activo);
  end if;

  return p_id_usuario;
end;
$$;

revoke all on function private.comprobar_alta_usuario(uuid, text, uuid, text, uuid[], uuid[], uuid[]) from public, anon, authenticated;
revoke all on function public.validar_alta_usuario(text, text, uuid, text, uuid[], uuid[], uuid[]) from public, anon;
grant execute on function public.validar_alta_usuario(text, text, uuid, text, uuid[], uuid[], uuid[]) to authenticated;
revoke all on function public.registrar_usuario(uuid, uuid, text, text, text, text, text, uuid, text, uuid[], uuid[], uuid[]) from public, anon, authenticated;
grant execute on function public.registrar_usuario(uuid, uuid, text, text, text, text, text, uuid, text, uuid[], uuid[], uuid[]) to service_role;
revoke all on function public.modificar_usuario(uuid, uuid, text, text, text, text, text, uuid[], uuid[], uuid[]) from public, anon, authenticated;
grant execute on function public.modificar_usuario(uuid, uuid, text, text, text, text, text, uuid[], uuid[], uuid[]) to service_role;

-- 7. Informes por área (D71): automáticos semanal y mensual de cada área, con sus destinatarios
alter table public.informes_cliente add column if not exists id_area uuid references public.areas_cliente(id);
drop index if exists public.ux_informes_cliente_periodo;
create unique index if not exists ux_informes_cliente_periodo_area
  on public.informes_cliente (id_cliente, (coalesce(id_area, '00000000-0000-0000-0000-000000000000'::uuid)), tipo, desde) where tipo <> 'PERSONALIZADO';

alter table public.informes_cliente_destinatarios add column if not exists id_area uuid references public.areas_cliente(id);
alter table public.informes_cliente_destinatarios drop constraint if exists informes_cliente_destinatarios_pkey;
alter table public.informes_cliente_destinatarios add column if not exists id uuid not null default gen_random_uuid();
alter table public.informes_cliente_destinatarios add primary key (id);
create unique index if not exists ux_informes_cliente_destinatarios
  on public.informes_cliente_destinatarios (id_cliente, (coalesce(id_area, '00000000-0000-0000-0000-000000000000'::uuid)), id_usuario);

create or replace function private.edificios_area(p_id_area uuid)
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(pg_catalog.array_agg(e.id order by e.id), '{}') from public.edificios e where e.id_area = p_id_area and e.activo;
$$;
revoke all on function private.edificios_area(uuid) from public, anon, authenticated;

drop function if exists private.guardar_informe_cliente(uuid, uuid[], text, date, date, text, uuid);
drop function if exists public.generar_informe_cliente(uuid, uuid[], date, date, text);
drop function if exists public.generar_informe_cliente_periodo(uuid, text, date);
drop function if exists public.destinatarios_informes_cliente(uuid);
drop function if exists public.guardar_destinatarios_informes_cliente(uuid, uuid[], uuid[]);
create or replace function private.guardar_informe_cliente(p_id_cliente uuid, p_edificios uuid[], p_tipo text, p_desde date, p_hasta date,
                                                           p_titulo text default null, p_usuario uuid default null,
                                                           p_id_area uuid default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_edificios uuid[] := (select pg_catalog.array_agg(distinct x order by x) from pg_catalog.unnest(p_edificios) x);
  v_datos jsonb := private.calcular_informe_cliente(p_id_cliente, v_edificios, p_tipo, p_desde, p_hasta)
    || pg_catalog.jsonb_build_object('area', (select pg_catalog.jsonb_build_object('id', a.id, 'nombre', a.nombre,
                                                'nombre_area', c.nombre_area)
                                              from public.areas_cliente a join public.clientes c on c.id = a.id_cliente
                                              where a.id = p_id_area));
begin
  if p_tipo = 'PERSONALIZADO' then
    insert into public.informes_cliente (id_cliente, id_area, tipo, desde, hasta, edificios, titulo, datos, generado_por)
    values (p_id_cliente, p_id_area, p_tipo, p_desde, p_hasta, v_edificios, nullif(pg_catalog.btrim(p_titulo), ''), v_datos, p_usuario)
    returning id into v_id;
  else
    insert into public.informes_cliente (id_cliente, id_area, tipo, desde, hasta, edificios, datos, generado_por)
    values (p_id_cliente, p_id_area, p_tipo, p_desde, p_hasta, v_edificios, v_datos, p_usuario)
    on conflict (id_cliente, (coalesce(id_area, '00000000-0000-0000-0000-000000000000'::uuid)), tipo, desde) where tipo <> 'PERSONALIZADO'
    do update set datos = excluded.datos, hasta = excluded.hasta, edificios = excluded.edificios,
                  generado_en = pg_catalog.now(), generado_por = excluded.generado_por, activo = true
    returning id into v_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.generar_informe_cliente(p_id_cliente uuid, p_edificios uuid[], p_desde date, p_hasta date,
                                                          p_titulo text default null, p_id_area uuid default null)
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
  if p_id_area is not null and not exists (select 1 from public.areas_cliente where id = p_id_area and id_cliente = p_id_cliente) then
    raise exception 'El área no es de este cliente' using errcode = '22023';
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
  return private.guardar_informe_cliente(p_id_cliente, p_edificios, 'PERSONALIZADO', p_desde, p_hasta, p_titulo, private.usuario_actual(), p_id_area);
end;
$$;

create or replace function public.generar_informe_cliente_periodo(p_id_cliente uuid, p_tipo text, p_fecha date default null,
                                                                  p_id_area uuid default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_p record;
  v_edificios uuid[] := case when p_id_area is null then private.edificios_cliente(p_id_cliente)
                             else private.edificios_area(p_id_area) end;
  v_zona text;
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para generar los informes de este cliente' using errcode = '42501';
  end if;
  if p_id_area is not null and not exists (select 1 from public.areas_cliente where id = p_id_area and id_cliente = p_id_cliente and activo) then
    raise exception 'El área no es de este cliente' using errcode = '22023';
  end if;
  if p_tipo not in ('SEMANAL', 'MENSUAL') then
    raise exception 'Tipo de informe no válido' using errcode = '22023';
  end if;
  if pg_catalog.cardinality(v_edificios) = 0 then
    raise exception 'No hay edificios activos en %', case when p_id_area is null then 'el cliente' else 'el área' end using errcode = '22023';
  end if;
  select coalesce(min(zona_horaria), 'Europe/Madrid') into v_zona from public.edificios where id = any (v_edificios);
  select * into v_p from private.periodo_informe(p_tipo, coalesce(p_fecha, (pg_catalog.now() at time zone v_zona)::date));
  return private.guardar_informe_cliente(p_id_cliente, v_edificios, p_tipo, v_p.desde, v_p.hasta, null, private.usuario_actual(), p_id_area);
end;
$$;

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
         case i.tipo when 'SEMANAL' then 'Informe semanal' else 'Informe mensual' end || ' · ' || c.nombre
           || coalesce(' · ' || ar.nombre, ''),
         pg_catalog.jsonb_build_object('id_informe_cliente', i.id, 'id_cliente', c.id,
           'cliente', c.nombre || coalesce(' · ' || ar.nombre, ''), 'tipo', i.tipo,
           'desde', i.desde, 'hasta', i.hasta, 'edificios', pg_catalog.cardinality(i.edificios),
           'totales', i.datos->'totales', 'horario', i.datos->'horario', 'marca', i.datos->'marca',
           'alarmas', (i.datos->'alarmas') - 'lista_muy_criticas' - 'por_regla')
  from public.informes_cliente i
  join public.clientes c on c.id = i.id_cliente
  left join public.areas_cliente ar on ar.id = i.id_area
  join public.informes_cliente_destinatarios d on d.id_cliente = i.id_cliente
       and coalesce(d.id_area, '00000000-0000-0000-0000-000000000000'::uuid) = coalesce(i.id_area, '00000000-0000-0000-0000-000000000000'::uuid)
       and ((i.tipo = 'SEMANAL' and d.semanal) or (i.tipo = 'MENSUAL' and d.mensual))
  join public.usuarios u on u.id = d.id_usuario and u.activo
  where i.id = p_id_informe and i.activo and i.tipo <> 'PERSONALIZADO' and private.usuario_alcanza_edificios(u.id, i.edificios)
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;

create or replace function public.destinatarios_informes_cliente(p_id_cliente uuid, p_id_area uuid default null)
returns table (id uuid, nombre text, email text, rol text, semanal boolean, mensual boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_edificios uuid[] := case when p_id_area is null then private.edificios_cliente(p_id_cliente)
                             else private.edificios_area(p_id_area) end;
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para configurar los informes de este cliente' using errcode = '42501';
  end if;
  return query
  select u.id, pg_catalog.concat_ws(' ', u.nombre, u.apellidos)::text, u.email::text, r.nombre::text,
         coalesce(d.semanal, false), coalesce(d.mensual, false)
  from public.usuarios u join public.roles r on r.id = u.id_rol
  left join public.informes_cliente_destinatarios d on d.id_cliente = p_id_cliente and d.id_usuario = u.id
       and coalesce(d.id_area, '00000000-0000-0000-0000-000000000000'::uuid) = coalesce(p_id_area, '00000000-0000-0000-0000-000000000000'::uuid)
  where u.activo and r.codigo <> 'ADMIN_SAAS' and pg_catalog.cardinality(v_edificios) > 0
    and private.usuario_alcanza_edificios(u.id, v_edificios)
  order by private.tipo_rol(r.codigo) desc, u.nombre;
end;
$$;

create or replace function public.guardar_destinatarios_informes_cliente(p_id_cliente uuid, p_semanal uuid[], p_mensual uuid[],
                                                                        p_id_area uuid default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  u uuid;
  v_edificios uuid[] := case when p_id_area is null then private.edificios_cliente(p_id_cliente)
                             else private.edificios_area(p_id_area) end;
begin
  if not private.usuario_puede_cliente(p_id_cliente, 'MODIFICAR_EDIFICIO') then
    raise exception 'Sin permiso para configurar los informes de este cliente' using errcode = '42501';
  end if;
  foreach u in array coalesce(p_semanal, '{}') || coalesce(p_mensual, '{}') loop
    if not private.usuario_alcanza_edificios(u, v_edificios) then
      raise exception 'Un destinatario no tiene acceso a todos los edificios del %', case when p_id_area is null then 'cliente' else 'área' end
        using errcode = '22023';
    end if;
  end loop;
  delete from public.informes_cliente_destinatarios
   where id_cliente = p_id_cliente and coalesce(id_area, '00000000-0000-0000-0000-000000000000'::uuid) = coalesce(p_id_area, '00000000-0000-0000-0000-000000000000'::uuid);
  insert into public.informes_cliente_destinatarios (id_cliente, id_area, id_usuario, semanal, mensual)
  select p_id_cliente, p_id_area, x, x = any (coalesce(p_semanal, '{}')), x = any (coalesce(p_mensual, '{}'))
  from (select distinct pg_catalog.unnest(coalesce(p_semanal, '{}') || coalesce(p_mensual, '{}')) as x) y;
end;
$$;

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
  v_area integer := 0;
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
      continue when exists (select 1 from public.informes_cliente where id_cliente = e.id and id_area is null and tipo = t and desde = v_p.desde);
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

  -- Informe de cada área del cliente (D71): los edificios activos del área
  for e in select a.id, a.id_cliente, min(ed.zona_horaria) as zona_horaria, pg_catalog.array_agg(ed.id order by ed.id) as edificios
           from public.areas_cliente a join public.edificios ed on ed.id_area = a.id and ed.activo
           where a.activo group by a.id, a.id_cliente loop
    v_hoy := coalesce(p_fecha, (pg_catalog.now() at time zone e.zona_horaria)::date);
    foreach t in array array['SEMANAL', 'MENSUAL'] loop
      continue when t = 'SEMANAL' and extract(isodow from v_hoy) <> 1;
      continue when t = 'MENSUAL' and extract(day from v_hoy) <> 1;
      select * into v_p from private.periodo_informe(t, v_hoy);
      continue when exists (select 1 from public.informes_cliente where id_area = e.id and tipo = t and desde = v_p.desde);
      continue when not exists (select 1 from public.resumenes_diarios where id_edificio = any (e.edificios) and fecha between v_p.desde and v_p.hasta);
      begin
        v_id := private.guardar_informe_cliente(e.id_cliente, e.edificios, t, v_p.desde, v_p.hasta, null, null, e.id);
        v_emails := v_emails + private.encolar_email_informe_cliente(v_id);
        v_area := v_area + 1;
      exception when others then
        raise warning 'Informe % del área %: %', t, e.id, sqlerrm;
      end;
    end loop;
  end loop;

  if v_emails > 0 then perform private.llamar_api_avisos(); end if;
  return pg_catalog.jsonb_build_object('informes', v_inf, 'informes_cliente', v_cli, 'informes_area', v_area, 'emails', v_emails);
end;
$$;

revoke all on function private.guardar_informe_cliente(uuid, uuid[], text, date, date, text, uuid, uuid) from public, anon, authenticated;
revoke all on function public.generar_informe_cliente(uuid, uuid[], date, date, text, uuid) from public, anon;
grant execute on function public.generar_informe_cliente(uuid, uuid[], date, date, text, uuid) to authenticated;
revoke all on function public.generar_informe_cliente_periodo(uuid, text, date, uuid) from public, anon;
grant execute on function public.generar_informe_cliente_periodo(uuid, text, date, uuid) to authenticated;
revoke all on function private.encolar_email_informe_cliente(uuid) from public, anon, authenticated;
revoke all on function public.destinatarios_informes_cliente(uuid, uuid) from public, anon;
grant execute on function public.destinatarios_informes_cliente(uuid, uuid) to authenticated;
revoke all on function public.guardar_destinatarios_informes_cliente(uuid, uuid[], uuid[], uuid) from public, anon;
grant execute on function public.guardar_destinatarios_informes_cliente(uuid, uuid[], uuid[], uuid) to authenticated;
revoke all on function public.preparar_informes(date) from public, anon, authenticated;
grant execute on function public.preparar_informes(date) to service_role;

revoke all on function public.validar_area_edificio() from public, anon, authenticated;
revoke all on function public.validar_usuario_area() from public, anon, authenticated;
revoke all on function private.usuario_ve_todo_cliente(uuid) from public, anon;
grant execute on function private.usuario_ve_todo_cliente(uuid) to authenticated;
revoke all on function private.areas_accesibles() from public, anon;
grant execute on function private.areas_accesibles() to authenticated;
revoke all on function public.areas_de_cliente(uuid) from public, anon;
grant execute on function public.areas_de_cliente(uuid) to authenticated;
revoke all on function public.guardar_area_cliente(uuid, text, text, text, uuid) from public, anon;
grant execute on function public.guardar_area_cliente(uuid, text, text, text, uuid) to authenticated;
revoke all on function public.retirar_area_cliente(uuid) from public, anon;
grant execute on function public.retirar_area_cliente(uuid) to authenticated;
revoke all on function public.asignar_area_edificio(uuid, uuid) from public, anon;
grant execute on function public.asignar_area_edificio(uuid, uuid) to authenticated;
revoke all on function public.nombrar_areas_cliente(uuid, text, text) from public, anon;
grant execute on function public.nombrar_areas_cliente(uuid, text, text) to authenticated;

commit;
