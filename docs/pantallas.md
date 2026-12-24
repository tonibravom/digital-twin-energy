# Pantallas y funcionamiento general

Especificación de la navegación y de las pantallas de la plataforma (salvo la página de edificio, que se define aparte). Es el guion de la Fase 3 y está acordada el 21/10/2026.

## 1. Mapa de pantallas

```
Login
 └─► Enrutado según rol y alcance
      ├─► Ámbito PLATAFORMA (admin SaaS) ── lista de Partners
      │      └─► Ámbito PARTNER ─────────── lista de Clientes
      │             └─► Ámbito CLIENTE ──── lista de Edificios
      │                    └─► Página de EDIFICIO (se define aparte)
      └─► (cada usuario entra en el nivel que le corresponde)
```

Las tres pantallas de ámbito son **una sola plantilla** que cambia según el nivel (maestro §19: una única aplicación y un esquema de dashboard coherente).

## 2. Login y enrutado

Login con email y contraseña (Supabase Auth). Incluye "¿Has olvidado la contraseña?". No hay registro público: los usuarios se crean por invitación.

Tras iniciar sesión, la plataforma lee el **rol** y el **alcance** del usuario y decide a qué pantalla va:

| Usuario | Pantalla de entrada |
|---|---|
| Administrador de la plataforma (ADMIN_SAAS) | Ámbito **Plataforma** |
| Admin o técnico de un Partner | Ámbito **Partner** de su Partner. Si pertenece a varios, primero elige cuál |
| Usuario de cliente con varios edificios | Ámbito **Cliente**. Si tiene acceso a varios clientes, primero elige cuál |
| Usuario de cliente con **un solo edificio** | Directo a la **página del edificio** |
| Usuario sin ninguna asignación activa | Mensaje "Su cuenta no tiene edificios asignados. Contacte con su administrador" |

## 3. Plantilla de ámbito (los tres niveles)

```
┌──────────────────────────────────────────────────────────────────┐
│ Logo │ Plataforma › Partner Norte › Cliente Hotel Sol   [usuario▾]│  ← cabecera y ruta
├──────┬───────────────────────────────────────────────────────────┤
│ Menú │  KPIs del año: Energía · Emisiones · Agua · Renovables      │  ← franja de KPIs
│      │  (valor y % frente al mismo periodo del año anterior)       │
│ Inicio├─────────────────────────────┬─────────────────────────────┤
│ Análisis│        MAPA               │  PENDIENTES (solo Partner)  │
│ Alarmas │   edificios del ámbito    │  edificios en parametriz.   │
│ Usuarios├─────────────────────────────┴─────────────────────────────┤
│ Config. │  LISTA (Partners / Clientes / Edificios)  [Buscar] [Filtros] [+ Nuevo] │
└──────┴───────────────────────────────────────────────────────────┘
```

| Nivel | Título | La lista muestra | Al pulsar un elemento |
|---|---|---|---|
| Plataforma | "Plataforma" | Partners | Ámbito de ese Partner |
| Partner | Nombre del Partner | Clientes | Ámbito de ese Cliente |
| Cliente | Nombre del Cliente | Edificios | Página del edificio |

- **Ruta de navegación:** cada tramo es un enlace para volver al nivel superior. Un usuario solo ve los tramos a los que tiene acceso: un usuario de cliente no ve "Plataforma" ni el Partner.
- **El mapa** muestra los edificios de todo el ámbito, agrupados en racimos cuando están cerca:
  - el color indica el estado del edificio (ver apartado 5);
  - al pulsar un edificio se abre una ficha breve con su nombre, cliente, consumo del año y alarmas, y el botón "Ir al edificio".

### Pantalla de cliente (D65, migración 063)

- **Cabecera:** Alarmas (con el número de abiertas, en rojo si hay críticas), Indicadores, Informes, Ficha del cliente y Configuración (próximamente).
- **Áreas (D71, migración 068):** si el cliente tiene áreas, bajo el título aparece «Área: [Todas ▾]», un desplegable con casillas para elegir una o varias (D72: buscador si hay muchas, nº de edificios de cada una, «Sin área»; se aplica al cerrarlo y se recuerda). Al elegir, todo (KPIs, mapa, comparativa, lista, indicadores, alarmas, búsqueda e informes) pasa a esa área y el subtítulo la nombra. Con «Todas», o con varias elegidas, la lista ofrece **Edificios / Áreas** para comparar esas áreas entre sí (con la variación o el % del total). Quien solo tiene un área entra directamente en ella y no ve las demás.
- **Informes del cliente (D68, migración 066):** lo mismo que el informe del edificio con los datos de varios edificios juntos. El **semanal** (lunes) y el **mensual** (día 1) se generan solos con **todos** los edificios activos del cliente y se envían por email a quien elige el Partner (solo personas con acceso a todos los edificios). **A demanda**: los usuarios del cliente y del Partner eligen los edificios (vienen marcados los que deja la búsqueda; botones Todos, Ninguno y Los de la búsqueda) y el periodo (semana, mes, trimestre, año, últimos 12 meses o fechas libres, hasta un año y como muy tarde ayer), con título opcional; quien lo generó o el Partner lo puede quitar de la lista. Contenido: resumen del conjunto con el desglose por fuente y su variación (frente al periodo anterior y al mismo del año pasado, solo edificios con datos en los dos), emisiones evitadas y árboles, fuera de horario (de los informes de cada edificio; solo semanal y mensual), consumo por día, **tabla comparativa por edificio** (energía, kWh/m², variación, emisiones, agua, renovable, alarmas, sin comunicación y % de datos; de más a menos kWh/m²), indicadores normalizados del conjunto en el periodo, alarmas (las que más han saltado y las muy críticas, con su edificio) y calidad de los datos. Sin anexo por edificio. Página `/cliente/<id>/informe/<id>` con **Descargar PDF**.
- **Franja de KPIs** del año (apartado 4).
- **Mapa** (OpenStreetMap con Leaflet): un punto por edificio con el color de su estado; al abrir la pantalla se encuadran todos; «Ver todos» vuelve a esa vista tras hacer zoom; al pulsar un punto, su ficha breve (uso, municipio, estado, kWh/m² de los últimos 12 meses, alarmas, sensores sin comunicación) e «Ir al edificio». Teselas configurables con `VITE_MAPA_TESELAS` y `VITE_MAPA_ATRIBUCION` (por defecto, OpenStreetMap; con muchos usuarios conviene un proveedor con clave).
- **Comparativa de edificios** (ranking simple, BASIC): un indicador de D64 del año móvil por edificio, de mejor a peor, con la línea del conjunto del cliente (suma de consumos entre suma de superficies) y su variación. Cada barra lleva el uso del edificio.
- **Buscador (D66, migración 064):** nombre, código, dirección (con abreviaturas: «paseo gracia» encuentra «Pº de Gràcia»), CUPS, contador, contrato o póliza y nº de serie de equipos, desde 3 caracteres; filtra la lista y el mapa y cada edificio dice por qué ha coincidido (p. ej. «CUPS ES00…0F · Electricidad · red»; «de baja» si el suministro lo está). Al pulsar la coincidencia de un suministro se abre el edificio en la pestaña Suministros con él desplegado.
- **Lista de edificios** con dirección, uso, energía, emisiones, agua y generación renovable (con su variación), alarmas y sensores sin comunicación (D67).
- **Alarmas:** abiertas, críticas, sin comunicación o todas; al pulsar una, el edificio en esa alarma. **Indicadores:** la ficha del año móvil del conjunto con el valor de cada edificio y «Comparar edificios» (lleva a la comparativa con ese indicador).

## 4. KPIs

Año en curso hasta hoy, comparado con **el mismo periodo del año anterior**.

| KPI | Cálculo | Unidad |
|---|---|---|
| **Consumo de energía** | Toda la energía que consume el edificio: electricidad importada de la red + gas + renovable consumida (fotovoltaica y eólica autoconsumidas + solar térmica, geotermia y biomasa) | kWh (MWh si es grande) |
| **Emisiones** | (electricidad importada × 0,183 + gas × 0,182) / 1000. Las renovables no emiten | tCO₂e |
| **Consumo de agua** | Suma de consumos de agua | m³ |
| **Generación renovable** | Fotovoltaica + eólica + solar térmica + geotermia + biomasa, con el **% de cobertura renovable** (renovable consumida / consumo de energía) y las **emisiones evitadas** | kWh y % |

- Debajo de cada KPI: **variación %** frente al año anterior. Verde si baja el consumo o las emisiones, o si sube la generación renovable; rojo en el caso contrario.
- La variación se calcula **solo con edificios que tienen datos en ambos periodos**, para que un edificio nuevo no la distorsione. Se indica, por ejemplo, "Comparación sobre 2 de 3 edificios".
- **Desglose por fuente (D67)**, en letra pequeña bajo cada KPI y cada fuente con su % del total de la tarjeta (gris con barrita, D69) y su variación (▲▼): energía (electricidad de red, gas, renovable autoconsumida), emisiones (electricidad, gas) y generación renovable (cada tecnología). Solo salen las fuentes con valor. Los **factores de emisión** usados se ven al pasar el ratón por el desglose de Emisiones; se cambian en *Parámetros* (solo el administrador) y se aplican según su fecha de vigencia.
- **Emisiones evitadas** (D67), en la tarjeta de generación renovable: la renovable eléctrica (también la exportada) × factor de la electricidad + la térmica × factor del gas, con su variación y su equivalencia en **árboles** (los que absorben esas emisiones en un año; parámetro `CO2_ABSORCION_ARBOL`, 22 kgCO₂ por árbol y año por defecto).
- **Lista de edificios (y de clientes y partners):** energía, emisiones, agua y generación renovable del año; debajo, según el interruptor «Variación / % del total» (D69), su variación (▲▼, en color) o su peso sobre el total de todo el ámbito (gris con barrita; aunque haya búsqueda); en la de edificios del cliente, además, alarmas y sensores sin comunicación. Los kWh/m² se consultan en la comparativa.

*Soporte en la base de datos (022):*
- `kpis_ambito(nivel, id)` da los KPIs de la franja;
- `kpis_lista(nivel, id)` da las columnas de la lista con sus variaciones (065);
- ambas leen `resumenes_diarios`, que rellena el motor (Fase 5).

## 5. Estados de los edificios (mapa y lista)

| Color | Significado | Origen |
|---|---|---|
| Verde | Operativo y sin incidencias | `edificios.estado` = OPERATIVO |
| Rojo | Alarmas activas | `eventos_alarma` abiertos |
| Naranja | Sensores sin comunicación | `estado_comunicacion` |
| Gris | Pendiente de parametrización | `edificios.estado` = PENDIENTE_PARAMETRIZACION |
| Gris tachado | Suspendido | `edificios.estado` = SUSPENDIDO |

Las bajas no aparecen salvo que se active el filtro "Incluir bajas".

## 6. Lista con búsqueda avanzada

**Buscador:** texto libre sobre nombre, código, CIF y municipio. En la lista de edificios del cliente, también dirección y datos de suministros (D66, ver la pantalla de cliente).

**Columnas por nivel:**

| Plataforma (Partners) | Partner (Clientes) | Cliente (Edificios) |
|---|---|---|
| Nombre | Nombre | Nombre y código |
| Estado | Estado | Estado (color) |
| Nº clientes / edificios | Nº edificios | Municipio / provincia |
| Energía y tCO₂ del año, variación % | Energía y tCO₂ del año, variación % | Energía, tCO₂, agua, renovables, variación % |
| Alarmas activas | Alarmas activas | Alarmas activas |
| Edificios sin comunicación | Edificios sin comunicación | Sensores sin comunicación |
| | | Modalidad y 3D |

**Filtros avanzados** (todos salen de campos existentes):
- estado;
- provincia y municipio;
- uso del edificio;
- superficie (rango);
- modalidad (BASIC / PRO / PREMIUM);
- complemento 3D;
- "con alarmas activas";
- "con incidencias de comunicación";
- "pendiente de parametrización".

Ordenación por cualquier columna y exportación a Excel/CSV de la lista filtrada.

## 7. Botones según permisos

Los botones aparecen según los **permisos** del usuario, no según la pantalla. La seguridad real la sigue garantizando la base de datos.

| Botón | Dónde | Permiso necesario |
|---|---|---|
| Nuevo Partner / Editar Partner | Plataforma | Solo ADMIN_SAAS |
| Nuevo cliente / Editar cliente | Partner | CREAR_CLIENTE / MODIFICAR_CLIENTE |
| Dar de baja cliente | Ficha de cliente | DAR_BAJA_CLIENTE |
| Nuevo edificio / Editar edificio | Cliente | CREAR_EDIFICIO / MODIFICAR_EDIFICIO |
| Dar de baja edificio | Ficha de edificio | DAR_BAJA_EDIFICIO |

Por ejemplo, el administrador de la plataforma, al bajar a un cliente, también ve "Nuevo edificio". El técnico de un Partner, que no puede crear clientes, no ve ese botón.

"Nuevo edificio" crea el edificio en estado **pendiente de parametrización** y abre el asistente de configuración (`docs/configuracion-partner.md`).

## 8. Panel "Pendientes" (solo nivel Partner)

Lista de edificios en parametrización, con su avance: "7 de 9 requisitos" y una barra de progreso (`estado_parametrizacion_edificio`). Al pulsar uno se abre el asistente en el punto donde se dejó.

## 9. Cabecera y menú (D44, 02/11/2026)

**No hay menú lateral**: toda la anchura es para el contenido. La cabecera es una sola fila:
- **izquierda:** logotipo y nombre de la plataforma (lleva a Inicio);
- **derecha:** **campana** con el número de alarmas activas de los edificios del usuario (al pulsarla, la lista por edificio, que lleva a cada uno) y el **usuario**, con un desplegable: Mi cuenta, Usuarios (administradores y Partners) y Cerrar sesión.

Las opciones generales que se vayan añadiendo (análisis, plantillas, parámetros, auditoría) irán en ese desplegable o como enlaces de la cabecera. Quién podrá ver cada una:

| Opción | Plataforma | Partner | Cliente |
|---|---|---|---|
| Inicio (pantalla de ámbito) | ✔ | ✔ | ✔ |
| Análisis › Indicadores | ✔ | ✔ | ✔ |
| Análisis › Benchmarking | ✔ | ✔ | ✔ (según modalidad) |
| Alarmas e incidencias | ✔ | ✔ | ✔ |
| Usuarios | ✔ | ✔ (los de su Partner y clientes) | Solo consulta su perfil |
| Plantillas de dispositivo | ✔ (globales) | ✔ (propias) | — |
| Parámetros (factores CO₂, umbrales) | ✔ | — | — |
| Auditoría | ✔ | ✔ (sus edificios) | — |
| Mi cuenta / Cerrar sesión | ✔ | ✔ | ✔ |

## 10. Análisis

**Indicadores** (todas las modalidades), sobre el ámbito actual y filtrables por periodo:
- evolución mensual de energía, emisiones, agua y renovables, comparada con el año anterior;
- ratios por superficie: kWh/m² y kgCO₂e/m² (sobre la superficie útil del edificio);
- % de autoabastecimiento renovable: generación renovable / (consumo + generación renovable);
- reparto del consumo por tipo de suministro.

**Benchmarking** (comparación entre edificios):
- ranking de edificios por kWh/m², kgCO₂e/m² y variación anual;
- comparación entre edificios del **mismo uso** (oficinas con oficinas, hoteles con hoteles);
- según el maestro, el benchmarking **avanzado** es de la modalidad **PRO** o superior. En BASIC se muestra el ranking simple.

## 11. Otros criterios

- **Adaptable a móvil:** en pantallas pequeñas el menú se pliega y el mapa pasa debajo de los KPIs.
- **Idioma:** español. Todos los textos en un único archivo, para poder traducirlos más adelante.
- **Marca configurable** (venta): nombre, logo y colores desde la configuración de la instalación.
- **Fechas y horas** en la zona horaria del edificio; números con formato español (1.234,5).

## 12. Pendiente de definir

| Tema | Nota |
|---|---|
| Página de edificio (HOY, 3D, históricos y gráficas) | Siguiente documento |
| Fórmulas exactas del benchmarking avanzado (normalización por clima, ocupación, horario) | Maestro: P2 |
| Cálculo de `resumenes_diarios` por el motor | Hecho (032) |
