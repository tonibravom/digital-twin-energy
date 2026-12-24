# CLAUDE.md — Plataforma de Gemelo Digital y Gestión Energética de Edificios

Instrucciones para Claude Code. Se leen al inicio de cada sesión. Mantener breve y actualizado.

## Producto
Plataforma multi-tenant de monitorización energética y gemelo digital 3D (GLB) de edificios.
**Se vende como copia única con cesión total del código:** el comprador contrata y opera su propio Supabase, API y frontend. Todo debe ser instalable y comprensible por un tercero sin ayuda del autor.

Jerarquía dentro de una instalación: **ADMIN (rol `ADMIN_SAAS`) → PARTNER (tabla `proveedores`) → CLIENTE → (ÁREA, opcional, D71) → EDIFICIO → PLANTA → RECINTO → DISPOSITIVO/SENSOR**. Alcance de los usuarios del cliente: todo el cliente, áreas o edificios concretos.
- El motor y los catálogos son de la plataforma. El Partner solo parametriza (asigna sensores a entradas), nunca crea fórmulas.
- Referencias:
  - `docs/maestro.md` (documento maestro);
  - `docs/decisiones.md` (prevalece sobre el maestro);
  - `docs/instalacion.md`, `docs/dimensionamiento.md`, `docs/seguridad.md`;
  - `docs/conectores.md` y `docs/configuracion-partner.md` (especificación del asistente de alta de dispositivos);
  - `docs/pantallas.md` (navegación, plantilla de ámbito de 3 niveles, KPIs, listas y permisos);
  - `docs/pagina-edificio.md` (panel: pestañas a la izquierda y el 3D con gráfica flotante; sin 3D, sensores y gráfica);
  - `docs/configuracion-edificio.md` (alta guiada, edición, sustituciones, GLB, Excel, calendario);
  - `docs/edificios-existentes-historicos.md` (equipos existentes, importaciones por lotes, resúmenes antiguos, recálculo);
  - `docs/modelos-3d.md` (de Revit o Blender al visor: exportar, preparar con `herramientas/modelo3d` y publicar; los GLB nunca van al repositorio);
  - `docs/demo_limpiar.sql`, `docs/demo_torre.sql`, `docs/demo_torre_modelo3d.sql`, `docs/demo_torre_suministros.sql`, `docs/demo_torre_produccion.sql`, `docs/demo_torre_historico_suministros.sql` y `docs/demo_torre_indicadores.sql` (edificio de demostración con los simuladores); `docs/demo_cliente.sql`, `docs/demo_historico_edificio.sql` y `docs/demo_areas.sql` (residencia y centro de salud del mismo cliente, D65, y sus áreas, D71; el borrado físico solo se admite en edificios `DEMO-*`);
  - `docs/usuarios-acceso.md` (altas, contraseña inicial, doble factor y recuperación de contraseña por email).
- Si el código contradice esos documentos, PREGUNTAR antes de cambiar nada.

## Alcance actual
**Se desarrolla solo la modalidad BASIC** (decisión D21). PRO/PREMIUM (análisis energético, predicción, Datadis, validación de facturas) quedan fuera por ahora: no implementarlos sin indicación expresa.

## Arquitectura
| Pieza | Tecnología | Repo |
|---|---|---|
| Frontend | Vue 3 + Vite, sitio estático en Render | `digital-twin-energy-web` |
| API / motor | Python + FastAPI | `digital-twin-energy-api` |
| BD | Supabase obligatorio (PostgreSQL + Auth + RLS + Storage bucket privado `modelos-3d`) | `supabase/migrations/` |

## Reglas de seguridad (no negociables)
1. La frontera de seguridad es RLS + API. Ocultar en HTML no es seguridad.
2. **Toda tabla nueva lleva `enable row level security` en la MISMA migración que la crea.** `select * from public.verificar_rls()` debe devolver 0 filas.
3. La `service_role` key solo en variables de entorno de la API. Nunca en el frontend ni en el repositorio.
4. Funciones `security definer`:
   - `set search_path = ''`;
   - nombres totalmente cualificados;
   - `revoke all ... from public, anon`;
   - `grant execute` solo a quien toque.
5. Toda relación entre entidades valida que pertenecen al mismo edificio mediante un trigger, aunque RLS ya filtre.
6. Usuarios, roles y asignaciones solo se escriben desde la API (`service_role`), nunca desde el navegador. Toda comprobación de acceso pasa por `private.usuario_actual()`, que exige contraseña cambiada y, si aplica, el código por email de la sesión.
7. **Toda lectura entra por `public.procesar_lecturas()`** (o `procesar_lecturas_token`; los históricos, por `procesar_lote_lecturas` o `procesar_lote_token`). Ningún conector inserta directamente en `lecturas`. Protocolos nuevos = fila en `tipos_conexion` con sus esquemas + conector en la API; nunca tablas por protocolo. Ver `docs/conectores.md`.
8. **Energía consumida** = electricidad importada + gas + renovable consumida (FV y eólica − exportada + térmicas). Emisiones: solo importada y gas. Misma definición en KPIs, HOY y Sankey.
9. El motor (032) calcula por edificio en la base de datos (`motor_calcular`, cola `motor_pendiente`, pg_cron `motor_15min`). Los KPIs de los dashboards salen SIEMPRE de `kpis_ambito` / `kpis_lista` (sobre `resumenes_diarios`); el mapa, la comparativa, las alarmas y la ficha de las pantallas de ámbito, de `edificios_mapa`, `indicadores_ambito`, `alarmas_ambito` y `ficha_cliente` (063, D65), y la búsqueda (nombre, dirección, CUPS, contador, póliza) de `buscar_ambito` (064, D66); y la página de edificio de `hoy_edificio`, `potencia_edificio`, `fuentes_hoy_edificio`, `ambiente_edificio`, `clima_edificio`, `suministros_edificio`, `consumo_mensual_suministro`, `produccion_edificio`, `alarmas_edificio` (y `reglas_alarma_edificio` para configurarlas, `historico_alarmas` y `cronologia_alarma` para el histórico; las peticiones de servicio, de `pds_edificio` (060, D63, formato en `docs/pds-formato.md`); los indicadores normalizados, de `indicadores_edificio`, `serie_indicador` e `indicadores_anuales` (061 y 062, D64; guardados por día en `indicadores_diarios`, pg_cron `indicadores_15min`); los informes, de `informes` (056, D61) y, los del cliente, de `informes_cliente` (066, D68); el motor de alarmas, `motor_alarmas`, 053, D59), `sankey_energia`, `serie_energia`, `series_energia_edificio`, `serie_magnitud`, `serie_sensor` y `sensores_estado_edificio`. Nunca se suman lecturas desde la web.
10. Tablas grandes (`lecturas`, `valores_magnitud`): políticas con `columna in (select private.xxx_accesibles())`, nunca funciones evaluadas por fila. Las funciones que leen lecturas de muchos sensores (p. ej. `sensores_estado_edificio`) hacen un control de acceso al principio y leen como security definer (050).

## Convenciones de base de datos
- Nombres en español, snake_case. PK `id uuid default gen_random_uuid()`; catálogos `smallint identity`.
- Baja lógica con `activo` + fechas y check de coherencia. **Nunca borrado físico**, salvo la retención de `lecturas` (año actual − 4, por particiones).
- Sustituir dispositivo/sensor = `sustituir_sensor` / `sustituir_dispositivo`; nueva versión de GLB = `sustituir_modelo_3d`. Nunca editar "a mano" esas sustituciones.
- `updated_at` mediante el trigger `public.set_updated_at()`. La auditoría es automática (trigger `trg_auditoria`): al crear una tabla de configuración, añadirla a la lista de 012.
- Timestamps `timestamptz` en UTC; la interfaz usa `edificios.zona_horaria`.
- **Modelos 3D: EDIFICIO o RECINTO (nunca planta).** Un modelo activo por edificio y otro por recinto. `modelos_3d.id_edificio` siempre informado. Rutas: `edificios/<id>/modelos/x.glb` y `recintos/<id>/modelos/x.glb`. Primero se crea el registro y luego se sube el archivo.
- `lecturas`: PK (id_sensor, fecha_hora), particionada por mes en el esquema `particiones`. Ingesta con `on conflict do nothing`. Calidad: 0 válida, 1 estimada, 2 corregida.
- Migraciones idempotentes (`if not exists`, `drop ... if exists`). Una migración aplicada nunca se edita: se crea otra nueva.

## Flujo de trabajo
- Nunca ejecutar contra producción. Entornos: local (`supabase start`) → staging → producción.
- Antes de dar por bueno un cambio de BD, deben pasar `npx supabase db reset` y `npx supabase test db`.
- Cada cambio de RLS lleva pruebas pgTAP en `supabase/tests/database/` con dos Partners: lo que SÍ y lo que NO pueden hacer.
- Trabajar en una rama con commits pequeños y abrir PR a `main`. Indicar en el PR qué decisión implementa.
- Si falta una decisión funcional (ver "Pendientes" en `docs/decisiones.md`), preguntar; no inventarla.

## Comandos (Windows, PowerShell)
```powershell
npx supabase start          # BD local (requiere Docker Desktop)
npx supabase db reset       # recrea la BD local aplicando todas las migraciones
npx supabase test db        # pruebas pgTAP (779 a 24/12/2026: 47 seguridad + 51 conectores + 29 KPIs + 22 página de edificio + 18 Sankey + 28 configuración + 22 históricos + 28 importación + 37 usuarios + 22 Sentilo/LoRaWAN + 8 API REST + 11 recuperación + 21 edición de usuarios + 25 motor + 6 potencia + 20 panel de edificio + 5 campana de alarmas + 12 temperaturas y emisiones + 29 cuadros y usos + 19 series de energía + 7 plantas del modelo 3D + 14 etiquetas 3D + 10 volúmenes + 10 clima + 6 valor de hoy + 20 suministros + 14 producción + 38 alarmas + 10 averías simuladas + 12 histórico de alarmas + 20 informes + 9 comparativas + 16 PDS + 34 indicadores + 14 pantalla de cliente + 16 búsqueda + 24 informes del cliente + 14 confort + 31 áreas del cliente)
npx supabase db push        # SOLO contra el proyecto enlazado de staging
```
