-- =========================================================
-- DEMO · Áreas del cliente de demostración (D71, migración 068)
--
-- Crea tres áreas en el cliente de los edificios DEMO-* y asigna a cada edificio la suya:
--   Servicios centrales → DEMO-TORRE · Área residencial → DEMO-RESIDENCIA · Área sanitaria → DEMO-CENTRO-SALUD
-- Se puede ejecutar varias veces. Para probar el alcance por áreas, cree (o edite) un usuario del cliente
-- con alcance «Solo algunas áreas» y elija una: al entrar solo verá los edificios de esa área.
-- =========================================================
with cli as (
  select id_cliente as id from public.edificios where codigo = 'DEMO-TORRE'
),
nuevas as (
  insert into public.areas_cliente (id_cliente, codigo, nombre, descripcion)
  select cli.id, x.codigo, x.nombre, x.descripcion
  from cli, (values ('CENTRAL', 'Servicios centrales', 'Oficinas y servicios generales'),
                    ('RESIDENCIAL', 'Área residencial', 'Residencias de mayores'),
                    ('SANITARIA', 'Área sanitaria', 'Centros de salud')) x(codigo, nombre, descripcion)
  where not exists (select 1 from public.areas_cliente a where a.id_cliente = cli.id and a.codigo = x.codigo and a.activo)
  returning id
)
select count(*) as areas_creadas from nuevas;

update public.edificios e
set id_area = a.id
from public.areas_cliente a,
     (values ('DEMO-TORRE', 'CENTRAL'), ('DEMO-RESIDENCIA', 'RESIDENCIAL'), ('DEMO-CENTRO-SALUD', 'SANITARIA')) x(edificio, area)
where e.codigo = x.edificio and a.codigo = x.area and a.id_cliente = e.id_cliente and a.activo;

select e.codigo as edificio, a.nombre as area
from public.edificios e left join public.areas_cliente a on a.id = e.id_area
where e.codigo like 'DEMO-%' order by 1;
