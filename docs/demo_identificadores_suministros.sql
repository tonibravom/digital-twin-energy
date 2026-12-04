-- =========================================================
-- DEMO · Números de contador de los suministros de los edificios DEMO-* (para probar la búsqueda, D66)
--
-- Los scripts de demo guardaron en «contador» el tipo de equipo (Telegestionado 3F, G40, DN50…).
-- Este script pone números de contador ficticios, únicos por edificio y suministro, con el tipo detrás.
-- Se puede ejecutar varias veces. Solo toca edificios DEMO-*.
--
-- Para probar en la pantalla del cliente: busca un CUPS (o su final, p. ej. «0011DM0F»), uno de estos
-- números de contador (con o sin guiones) o una póliza (p. ej. «PZ-A-0204410»).
-- =========================================================
with s as (
  select su.id, su.tipo, e.codigo as edificio,
         lpad((abs(hashtext(e.codigo || '/' || su.codigo)) % 100000000)::text, 8, '0') as numero
  from public.suministros su
  join public.edificios e on e.id = su.id_edificio
  where e.codigo like 'DEMO-%'
),
el as (
  update public.suministros_electricidad x
  set contador = 'E-' || s.numero || ' (telegestionado 3F)'
  from s where s.id = x.id_suministro
  returning s.edificio, 'Electricidad' as tipo, x.cups, x.contador
),
ga as (
  update public.suministros_gas x
  set contador = 'G-' || s.numero || ' (G40)'
  from s where s.id = x.id_suministro
  returning s.edificio, 'Gas' as tipo, x.cups, x.contador
),
ag as (
  update public.suministros_agua x
  set contador = 'A-' || substr(s.numero, 1, 2) || '.' || substr(s.numero, 3, 2) || '.' || substr(s.numero, 5) || ' (DN50)'
  from s where s.id = x.id_suministro
  returning s.edificio, 'Agua' as tipo, x.contrato, x.contador
)
select edificio, tipo, cups as "CUPS o póliza", contador from el
union all select edificio, tipo, cups, contador from ga
union all select edificio, tipo, contrato, contador from ag
order by 1, 2;
