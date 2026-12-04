-- =========================================================
-- 065 · KPIs de las pantallas de ámbito con desglose (D67, 04/12/2026)
--
-- kpis_ambito añade, con su variación frente al mismo periodo del año anterior (solo edificios
-- comparables, como el resto):
--   · tco2_electricidad y tco2_gas: las emisiones de cada fuente (la suma es tco2);
--   · tco2_evitadas: emisiones evitadas por la generación renovable. La eléctrica (fotovoltaica y
--     eólica, también la exportada: sustituye electricidad de la red) × factor de la electricidad; la
--     térmica (solar térmica, geotermia, biomasa) × factor del gas, el combustible al que sustituye;
--   · arboles_equivalentes: árboles que absorben en un año esas emisiones evitadas, con el parámetro
--     CO2_ABSORCION_ARBOL (22 kgCO2/árbol·año por defecto; configurable en parametros_saas).
-- Las demás fuentes (electricidad, gas, renovable consumida, fotovoltaica, eólica, solar térmica,
-- geotermia, biomasa) ya salían con su variación.
-- kpis_lista añade la variación de emisiones, agua y generación renovable de cada elemento.
-- =========================================================
begin;

insert into public.parametros_saas (codigo, nombre, valor_numerico, unidad, descripcion, fecha_inicio)
select 'CO2_ABSORCION_ARBOL', 'CO2 que absorbe un árbol en un año', 22, 'kgCO2/árbol·año',
       'Para expresar las emisiones evitadas en árboles equivalentes. Valor medio orientativo de un árbol adulto; '
       'cada instalación puede poner el de su referencia (cerrando el vigente con fecha_fin e insertando otro).',
       date '2000-01-01'
where not exists (select 1 from public.parametros_saas where codigo = 'CO2_ABSORCION_ARBOL' and activo);

create or replace function private.variacion_pct(p_actual double precision, p_anterior double precision)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case when coalesce(p_anterior, 0) <> 0
              then round(((coalesce(p_actual, 0) - p_anterior) / p_anterior * 100)::numeric, 1) end;
$$;

create or replace function public.kpis_ambito(
  p_nivel text,
  p_id uuid default null,
  p_fecha date default current_date
)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with
  periodos as (
    select pg_catalog.date_trunc('year', p_fecha)::date as desde,
           p_fecha as hasta,
           (pg_catalog.date_trunc('year', p_fecha) - interval '1 year')::date as desde_ant,
           (p_fecha - interval '1 year')::date as hasta_ant
  ),
  edificios as (
    select id from public.edificios_de_ambito(p_nivel, p_id) as id
  ),
  datos as (
    select r.id_edificio, r.indicador, r.fecha, r.valor,
           (r.fecha between p.desde and p.hasta) as actual,
           case r.indicador
             when 'CONSUMO_ELECTRICIDAD' then r.valor * coalesce(public.factor_co2('FACTOR_CO2_ELECTRICIDAD', r.fecha), 0)
             when 'CONSUMO_GAS'          then r.valor * coalesce(public.factor_co2('FACTOR_CO2_GAS', r.fecha), 0)
           end as kg_co2,
           -- Emisiones evitadas (D67): la renovable eléctrica sustituye electricidad de la red; la térmica, gas
           case
             when r.indicador in ('GENERACION_FOTOVOLTAICA', 'GENERACION_EOLICA')
               then r.valor * coalesce(public.factor_co2('FACTOR_CO2_ELECTRICIDAD', r.fecha), 0)
             when r.indicador in ('GENERACION_SOLAR_TERMICA', 'GENERACION_GEOTERMIA', 'GENERACION_BIOMASA')
               then r.valor * coalesce(public.factor_co2('FACTOR_CO2_GAS', r.fecha), 0)
           end as kg_evitado
    from public.resumenes_diarios r
    cross join periodos p
    where r.id_edificio in (select id from edificios)
      and (r.fecha between p.desde and p.hasta or r.fecha between p.desde_ant and p.hasta_ant)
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
        coalesce(sum(d.kg_co2), 0) / 1000.0 as tco2,
        coalesce(sum(d.kg_co2) filter (where d.indicador = 'CONSUMO_ELECTRICIDAD'), 0) / 1000.0 as tco2_electricidad,
        coalesce(sum(d.kg_co2) filter (where d.indicador = 'CONSUMO_GAS'), 0) / 1000.0 as tco2_gas,
        coalesce(sum(d.kg_evitado), 0) / 1000.0 as tco2_evitadas
      from datos d
      group by d.id_edificio, d.actual
    ) x
  ),
  totales as (
    select pe.actual,
           (pe.id_edificio in (select id_edificio from comparables)) as comparable,
           sum(pe.energia) as energia, sum(pe.electricidad) as electricidad, sum(pe.gas) as gas,
           sum(pe.renovable_consumida) as renovable_consumida, sum(pe.tco2) as tco2, sum(pe.agua) as agua,
           sum(pe.ren_electrica + pe.ren_termica) as renovable, sum(pe.exportada) as exportada,
           sum(pe.fotovoltaica) as fotovoltaica, sum(pe.eolica) as eolica,
           sum(pe.solar_termica) as solar_termica, sum(pe.geotermia) as geotermia, sum(pe.biomasa) as biomasa,
           sum(pe.tco2_electricidad) as tco2_electricidad, sum(pe.tco2_gas) as tco2_gas, sum(pe.tco2_evitadas) as tco2_evitadas
    from por_edificio pe
    group by 1, 2
  ),
  indicadores(codigo, nombre, unidad, orden) as (
    values ('energia', 'Consumo de energía (importada + renovable consumida)', 'kWh', 1),
           ('tco2', 'Emisiones', 'tCO2e', 2),
           ('electricidad', 'Electricidad importada de la red', 'kWh', 3),
           ('gas', 'Gas', 'kWh', 4),
           ('renovable_consumida', 'Renovable consumida', 'kWh', 5),
           ('agua', 'Agua', 'm3', 6),
           ('renovable', 'Generación renovable', 'kWh', 7),
           ('exportada', 'Electricidad exportada a la red', 'kWh', 8),
           ('fotovoltaica', 'Solar fotovoltaica', 'kWh', 9),
           ('eolica', 'Eólica', 'kWh', 10),
           ('solar_termica', 'Solar térmica', 'kWh', 11),
           ('geotermia', 'Geotermia', 'kWh', 12),
           ('biomasa', 'Biomasa', 'kWh', 13),
           ('tco2_electricidad', 'Emisiones de la electricidad', 'tCO2e', 14),
           ('tco2_gas', 'Emisiones del gas', 'tCO2e', 15),
           ('tco2_evitadas', 'Emisiones evitadas por la generación renovable', 'tCO2e', 16)
  ),
  valores as (
    select i.codigo, i.nombre, i.unidad, i.orden,
           sum((pg_catalog.to_jsonb(t)->>i.codigo)::double precision) filter (where t.actual) as valor,
           sum((pg_catalog.to_jsonb(t)->>i.codigo)::double precision) filter (where t.actual and t.comparable) as actual_comparable,
           sum((pg_catalog.to_jsonb(t)->>i.codigo)::double precision) filter (where not t.actual and t.comparable) as anterior_comparable
    from indicadores i
    left join totales t on true
    group by i.codigo, i.nombre, i.unidad, i.orden
  )
  select pg_catalog.jsonb_build_object(
    'nivel', pg_catalog.upper(p_nivel),
    'id', p_id,
    'periodo', (select pg_catalog.jsonb_build_object('desde', desde, 'hasta', hasta) from periodos),
    'periodo_anterior', (select pg_catalog.jsonb_build_object('desde', desde_ant, 'hasta', hasta_ant) from periodos),
    'edificios', (select count(*) from edificios),
    'edificios_comparables', (select count(*) from comparables),
    'cobertura_renovable_pct', (select case when sum(energia) > 0
                                  then round((sum(renovable_consumida) / sum(energia) * 100)::numeric, 1) end
                                from totales where actual),
    'factores_co2', pg_catalog.jsonb_build_object(
       'electricidad', public.factor_co2('FACTOR_CO2_ELECTRICIDAD', p_fecha),
       'gas', public.factor_co2('FACTOR_CO2_GAS', p_fecha),
       'unidad', 'kgCO2e/kWh'),
    -- Árboles que absorben en un año las emisiones evitadas (parámetro CO2_ABSORCION_ARBOL)
    'arboles_equivalentes', (
      select case when public.factor_co2('CO2_ABSORCION_ARBOL', p_fecha) > 0
                  then round((sum(tco2_evitadas) * 1000 / public.factor_co2('CO2_ABSORCION_ARBOL', p_fecha))::numeric)
             end
      from totales where actual),
    'absorcion_arbol_kg', public.factor_co2('CO2_ABSORCION_ARBOL', p_fecha),
    'indicadores', (
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'codigo', codigo, 'nombre', nombre, 'unidad', unidad,
        'valor', coalesce(valor, 0),
        'variacion_pct', case when coalesce(anterior_comparable, 0) <> 0
          then round(((coalesce(actual_comparable, 0) - anterior_comparable) / anterior_comparable * 100)::numeric, 1)
        end) order by orden)
      from valores)
  );
$$;

drop function if exists public.kpis_lista(text, uuid, date);
create function public.kpis_lista(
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

revoke all on function private.variacion_pct(double precision, double precision) from public, anon;
grant execute on function private.variacion_pct(double precision, double precision) to authenticated, service_role;
revoke all on function public.kpis_ambito(text, uuid, date) from public, anon;
revoke all on function public.kpis_lista(text, uuid, date) from public, anon;
grant execute on function public.kpis_ambito(text, uuid, date) to authenticated, service_role;
grant execute on function public.kpis_lista(text, uuid, date) to authenticated, service_role;

commit;
