# Template de Arquitectura: Bots de WhatsApp para Turnos en n8n

> **Propósito:** Guía de arquitectura y buenas prácticas para que Claude Code construya
> workflows profesionales de n8n para bots de WhatsApp que agendan turnos.
> No es específica de un nicho: aplica a consultorios médicos, peluquerías,
> salones de estética, o cualquier servicio por cita previa.

---

## Índice

1. [Introducción](#1-introducción)
2. [Información requerida del cliente](#2-información-requerida-del-cliente)
3. [Arquitectura del workflow](#3-arquitectura-del-workflow)
4. [Principios de diseño](#4-principios-de-diseño)
5. [Esquema base de PostgreSQL](#5-esquema-base-de-postgresql)
6. [Patrones de prompting para el AI Agent](#6-patrones-de-prompting-para-el-ai-agent)
7. [Patrones de decisión: nodo vs IA vs híbrido](#7-patrones-de-decisión-nodo-vs-ia-vs-híbrido)
8. [Checklist de implementación](#8-checklist-de-implementación)
9. [Consideraciones legales y de privacidad](#9-consideraciones-legales-y-de-privacidad)

---

## 1. Introducción

### 1.1 Para qué sirve este template

Este archivo le da a Claude Code el contexto suficiente para construir un bot de WhatsApp
para turnos de forma profesional, sin reinventar la arquitectura en cada proyecto nuevo.

Cubre:
- Qué información pedirle al cliente antes de arrancar
- Cómo estructurar el workflow (7 secciones con roles claros)
- Cuándo usar IA y cuándo usar lógica determinística
- Esquema de base de datos listo para adaptar
- Template de system prompt parametrizable

### 1.2 Cuándo usarlo

Usá este template cuando el cliente necesita un bot de WhatsApp que:
- Agenda, modifica o cancela turnos
- Recolecta datos del cliente (nombre, contacto, motivo de consulta, etc.)
- Responde preguntas frecuentes administrativas (horarios, precios, ubicación)
- Deriva a un humano cuando el caso lo requiere

**No aplica para:** e-commerce, restaurantes con delivery, catálogos de productos,
soporte técnico general.

### 1.3 Cómo usarlo con Claude Code

Cuando tengas un cliente nuevo, abrí una conversación con Claude Code y decile:

```
Tenés el archivo `prompt_inspiracion_bots_turnos.md` como guía de arquitectura.
El cliente nuevo es [NOMBRE_NEGOCIO]. Acá está su briefing:

[pegás el briefing del cliente — ver Sección 2]

Construí el script de PowerShell para n8n siguiendo los patrones del template.
Nombre del workflow: "[NOMBRE_NEGOCIO] - Bot Turnos"
```

Claude Code va a usar este template para tomar decisiones de arquitectura sin
que tengas que explicarlas cada vez.

---

## 2. Información requerida del cliente

### 2.1 Categorías de información a recolectar

Antes de construir el bot, necesitás esta información del cliente. Recolectala
en una reunión inicial o por formulario.

**A. El negocio**
- Nombre comercial y nombre legal (si difieren)
- Dirección física y barrio/zona
- Horarios de atención al público
- Teléfono y WhatsApp de contacto humano (para derivaciones)
- Redes sociales y web (si quiere que el bot las mencione)

**B. Los profesionales**
- Nombre/s de quien/es atiende/n
- Si hay un solo profesional o varios (afecta la lógica de agenda)
- Si cada profesional tiene horarios distintos

**C. Los servicios**
- Lista de servicios o tipos de turno disponibles
- Duración estimada de cada uno
- Si hay diferencias de precio entre servicios

**D. La agenda**
- Sistema de turnos actual (Google Calendar, papel, Excel, otro)
- Política de cancelación (¿con cuánta anticipación?)
- Política de reprogramación
- Si acepta lista de espera

**E. Los datos del cliente**
- Qué datos recolecta el negocio de sus clientes
  (nombre, teléfono, DNI, email, obra social, fecha de nacimiento, etc.)
- Si tiene base de datos existente a migrar

**F. Las reglas del negocio**
- ¿Cuántos turnos puede tener un mismo cliente activos?
- ¿El turno se confirma automáticamente o requiere aprobación?
- ¿Hay turnos que solo se pueden sacar por teléfono (no por bot)?
- ¿Qué pasa si el cliente llega tarde? ¿Si falta?

**G. Las derivaciones a humano**
- ¿Cuándo quiere el cliente que el bot derive a una persona?
  (urgencias, reclamos, casos complejos, pedidos especiales)
- ¿Cómo avisa el bot que está derivando? (mensaje estándar)
- ¿Quién recibe la derivación y cómo? (WhatsApp personal, grupo, email)

**H. El tono de comunicación**
- ¿Formal o informal?
- ¿Tuteo o voseo?
- ¿El bot tiene nombre propio?
- ¿Hay algún mensaje de bienvenida o slogan que quieran conservar?

**I. Información administrativa**
- Precios de los servicios (¿el bot los informa? ¿o solo dice "consultá con nosotros"?)
- Formas de pago aceptadas
- Si hay señas o pagos anticipados
- Políticas especiales (descuento por puntualidad, pack de sesiones, etc.)

### 2.2 Template de briefing (copiable)

Usá este bloque como estructura para documentar al cliente. Completá o eliminá
las secciones que no apliquen.

```markdown
## Briefing: [NOMBRE_NEGOCIO]

### Negocio
- Nombre: 
- Tipo de servicio: 
- Dirección: 
- Horario de atención: 
- WhatsApp humano para derivaciones: 

### Profesionales
- Nombre/s: 
- ¿Cada uno tiene horario propio?: 

### Servicios y duración
- [Servicio 1]: X minutos — $XXX
- [Servicio 2]: X minutos — $XXX

### Agenda
- Herramienta actual: 
- Política de cancelación: 
- ¿Confirmación automática o manual?: 

### Datos a recolectar del cliente
- Obligatorios: nombre, teléfono, [otros]
- Opcionales: [otros]

### Reglas del negocio
- Máximo de turnos activos por cliente: 
- Restricciones especiales: 

### Derivación a humano
- Cuándo derivar: 
- Mensaje estándar de derivación: 

### Tono
- Formal / Informal: 
- Voseo / Tuteo: 
- Nombre del bot (si tiene): 

### Info administrativa que el bot puede dar
- ¿Informar precios?: Sí / No
- Formas de pago: 
- Otros datos que el bot puede responder: 
```

### 2.3 Cómo pasárselo a Claude Code

Una vez completado el briefing, pegalo completo en el prompt inicial junto con
la referencia a este template. Claude Code va a mapear cada campo del briefing
a los componentes de la arquitectura descritos en la Sección 3.

---

## 3. Arquitectura del workflow

### 3.1 Diagrama de flujo general

```
[WhatsApp] ──► [Webhook] ──► [Responder 200 OK]
                                    │
                             [Filtrar eventos]  ─── (ignorar, stop)
                                    │
                            [Normalizar chat_id]
                                    │
                       ┌─────[Tipo de mensaje]──────┐
                       │           │                 │
                   [Texto]      [Audio]          [Imagen]
                       │    [Whisper API]  [GPT-4 Vision]
                       └───────────┴─────────────────┘
                                    │
                               [Merge]
                                    │
                           [Redis: Push msg]
                                    │
                             [Wait 3–5 seg]
                                    │
                      [Redis: Get + Check debounce_id]
                                    │
                       ┌──── [¿Es el último?] ────┐
                      No                          Sí
                    [Stop]                         │
                                       [Redis: Delete lista]
                                                   │
                                    [Postgres: Leer estado]
                                                   │
                           ┌──── [¿Cliente nuevo?] ────┐
                       [Nuevo]                    [Recurrente]
                  [Inicializar]            [Cargar historial]
                           └──────────[Merge]───────────┘
                                                   │
                                           [AI Agent]
                                                   │
                              ┌──── [¿Derivar a humano?] ────┐
                          [Sí]                              [No]
                    [Aviso + stop]                           │
                                                  [Split en mensajes]
                                                           │
                                              [Loop: Send + Wait]
                                                           │
                                              [Postgres: Update estado]
                                                           │
                                              [Postgres: Guardar turno]
                                                           │
                                               [Log opcional]
```

### 3.2 Sección 1 — Recepción y filtros

**Propósito:** Recibir el mensaje de WhatsApp, responder 200 OK de inmediato
y descartar eventos irrelevantes antes de gastar recursos.

**Nodos:**

| Nodo | Tipo n8n | Rol |
|------|----------|-----|
| Webhook WA | `n8n-nodes-base.webhook` | Punto de entrada del mensaje |
| Responder 200 | `n8n-nodes-base.respondToWebhook` | Responde inmediatamente para evitar reintentos |
| IF: ¿Es mensaje? | `n8n-nodes-base.if` | Descarta delivery receipts, status updates, etc. |
| Normalizar | `n8n-nodes-base.code` | Extrae y normaliza el `chat_id` (solo dígitos, sin `@c.us`) |

**Buenas prácticas:**
- El nodo `Responder 200` va **antes** de cualquier procesamiento. WhatsApp reintenta
  el webhook si no recibe 200 en ~5 segundos, lo que duplica mensajes.
- El filtro de "¿Es mensaje?" verifica que `body.entry[0].changes[0].value.messages`
  exista y tenga longitud > 0. Ignorar cualquier otro tipo de evento (estados, presencia).
- La normalización extrae exactamente: `telefono` (solo número), `texto` (body del mensaje),
  `tipo` (text/audio/image/video), `timestamp`, `message_id`.

### 3.3 Sección 2 — Detección y normalización de tipo de mensaje

**Propósito:** Convertir cualquier tipo de entrada (texto, audio, imagen) a texto
para que el resto del flujo trabaje con una interfaz uniforme.

**Nodos:**

| Nodo | Tipo n8n | Rol |
|------|----------|-----|
| Switch Tipo | `n8n-nodes-base.switch` | Bifurca según tipo de mensaje |
| Transcribir Audio | `n8n-nodes-base.openAi` (operación: audio → transcriptions) | Whisper API |
| Analizar Imagen | `n8n-nodes-base.openAi` (operación: text → message con image_url) | GPT-4 Vision |
| Merge | `n8n-nodes-base.merge` (mode: Append) | Reunifica los tres caminos |

**Buenas prácticas:**
- Audio e imagen son **opcionales**. Activarlos solo si el briefing del cliente lo requiere.
  Agregan latencia y costo. Para la mayoría de los bots de turnos, solo texto es suficiente.
- Descargá el audio/imagen con un `n8n-nodes-base.httpRequest` usando la URL del webhook
  antes de mandarlo a OpenAI.
- El nodo Merge debe producir siempre la misma estructura de salida:
  `{ telefono, texto_normalizado, tipo_original, timestamp, message_id }`.

### 3.4 Sección 3 — Buffer de mensajes (debounce con Redis)

**Propósito:** Acumular mensajes enviados en ráfaga rápida y procesarlos juntos,
evitando que el bot responda a cada mensaje por separado cuando el usuario escribe
en varios trozos.

**Patrón de implementación con Redis:**

```
1. Redis RPUSH  → Agregar el mensaje a la lista del usuario
                  Key: debounce:{telefono}
                  Value: texto_normalizado

2. Redis SET    → Actualizar el debounce_id (UUID único por ráfaga)
                  Key: debounce_id:{telefono}
                  Value: uuid_actual
                  EX: 10  (expira en 10s como seguridad)

3. Wait         → Esperar 3–5 segundos (n8n-nodes-base.wait)

4. Redis GET    → Leer el debounce_id actual
                  Key: debounce_id:{telefono}

5. IF Debounce  → Comparar el debounce_id que teníamos con el actual
                  Si son distintos: STOP (otro mensaje llegó después)
                  Si son iguales: continuar

6. Redis LRANGE → Leer todos los mensajes acumulados
                  Key: debounce:{telefono}, 0, -1

7. Redis DEL    → Borrar la lista y el debounce_id
                  Keys: debounce:{telefono}, debounce_id:{telefono}

8. Code node    → Concatenar todos los mensajes en un solo string
```

**Nodos:**

| Nodo | Tipo n8n | Rol |
|------|----------|-----|
| Redis Push | `n8n-nodes-base.redis` (op: push) | Agrega mensaje a la cola |
| Redis Set ID | `n8n-nodes-base.redis` (op: set) | Actualiza debounce_id con TTL |
| Wait | `n8n-nodes-base.wait` | 3–5 segundos de espera |
| Redis Get ID | `n8n-nodes-base.redis` (op: get) | Lee el ID actual |
| IF Debounce | `n8n-nodes-base.if` | Verifica si este hilo sigue siendo el último |
| Redis LRange | `n8n-nodes-base.redis` (op: lrange) | Lee todos los mensajes acumulados |
| Redis Delete | `n8n-nodes-base.redis` (op: delete) | Limpia la cola |
| Concat Msgs | `n8n-nodes-base.code` | Une mensajes con salto de línea |

**Por qué Redis y no PostgreSQL para el debounce:**
Redis ofrece TTL nativo en cada clave (protección automática contra queues huérfanos),
operaciones atómicas de lista (RPUSH/LRANGE/DEL), y latencia de lectura/escritura
inferior a 1ms. Para el patrón de debounce, estas propiedades son críticas.
PostgreSQL puede reemplazarlo en instalaciones simples, pero requiere lógica manual
de limpieza y es más lento bajo carga.

### 3.5 Sección 4 — Estado y contexto

**Propósito:** Leer el estado persisitdo del cliente en Postgres para saber
en qué punto del flujo está y qué datos ya recolectamos.

**Nodos:**

| Nodo | Tipo n8n | Rol |
|------|----------|-----|
| PG Read Estado | `n8n-nodes-base.postgres` (op: executeQuery) | Lee `conversaciones_estado` |
| IF Nuevo | `n8n-nodes-base.if` | Verifica si el cliente tiene estado previo |
| PG Init Cliente | `n8n-nodes-base.postgres` (op: insert) | Crea fila en `clientes` + `conversaciones_estado` |
| PG Load Historial | `n8n-nodes-base.postgres` (op: executeQuery) | Carga últimos N turnos (opcional) |
| Merge Estado | `n8n-nodes-base.merge` | Reúne los dos caminos con el estado completo |

**Buenas prácticas:**
- El estado en Postgres debe contener todo lo necesario para que el AI Agent actúe
  sin depender de su propia memoria de conversación:
  `{ paso_actual, camino, datos_recolectados, ultimo_turno_id }`.
- Serializá `datos_recolectados` como JSON al pasarlo al AI Agent.
- Para el historial, limitá a los últimos 3–5 turnos. No cargar la historia completa.

### 3.6 Sección 5 — AI Agent

**Propósito:** Procesar el mensaje del usuario en lenguaje natural, avanzar
en la recolección de datos y generar una respuesta apropiada.

**Nodos:**

| Nodo | Tipo n8n | Rol |
|------|----------|-----|
| AI Agent | `@n8n/n8n-nodes-langchain.agent` | Orquestador de la conversación |
| OpenAI Model | `@n8n/n8n-nodes-langchain.lmChatOpenAi` | Modelo de lenguaje (GPT-4o recomendado) |
| Window Memory | `@n8n/n8n-nodes-langchain.memoryBufferWindow` | Memoria de conversación (opcional, K=5–10) |

**Tools opcionales (activar según briefing del cliente):**

| Tool | Cuándo usarlo |
|------|---------------|
| `Consultar disponibilidad` (HTTP/Postgres) | Si el cliente quiere que el bot sugiera fechas concretas |
| `Registrar turno` (Postgres) | Si el bot confirma el turno directamente (sin intervención humana) |
| `Buscar turno existente` (Postgres) | Para cancelaciones o reprogramaciones |

**Buenas prácticas:**
- El system prompt lleva el estado serializado en una sección `CONTEXTO ACTUAL`.
  Ver Sección 6 para el template completo.
- No uses Window Memory si el estado de conversación está en Postgres.
  Elegí uno de los dos. Postgres es más confiable para flujos con muchos pasos.
- El output del AI Agent debe ser siempre JSON parseable cuando está en modo
  de recolección de datos. Usá instrucciones explícitas en el prompt.

### 3.7 Sección 6 — Respuesta al usuario

**Propósito:** Enviar la respuesta al usuario por WhatsApp, fragmentada
en mensajes cortos con pausa entre cada uno para simular tipeo natural.

**Nodos:**

| Nodo | Tipo n8n | Rol |
|------|----------|-----|
| Parse Output | `n8n-nodes-base.code` | Extrae texto de respuesta y detecta flag de derivación |
| IF Derivar | `n8n-nodes-base.if` | Si `derivar: true`, bifurca a flujo de derivación |
| Split Msgs | `n8n-nodes-base.code` | Divide la respuesta en fragmentos de ≤ 1.000 chars por párrafo |
| Loop Send | `n8n-nodes-base.splitInBatches` (size: 1) | Itera un mensaje por vez |
| Send WA | `n8n-nodes-base.httpRequest` | POST a la API de WhatsApp con el fragmento |
| Wait Tipeo | `n8n-nodes-base.wait` | 1–2 seg entre mensajes (simula tipeo) |

**Buenas prácticas:**
- Límite de un mensaje de WhatsApp: 4.096 chars. Cortá siempre antes.
- Dividí preferentemente en párrafos (saltos de línea), no en el medio de una oración.
- El tiempo de espera entre mensajes puede ser fijo (1.5s) o proporcional
  al largo del mensaje (100ms por cada 10 chars, mínimo 1s).
- El nodo `Send WA` usa la API de WhatsApp Business (Meta). Configurá las credenciales
  de `Phone Number ID` y `Bearer Token` como credenciales n8n reutilizables.

### 3.8 Sección 7 — Persistencia y logs

**Propósito:** Actualizar el estado del cliente y persistir los datos de negocio
relevantes después de cada intercambio.

**Nodos:**

| Nodo | Tipo n8n | Rol |
|------|----------|-----|
| PG Update Estado | `n8n-nodes-base.postgres` (op: executeQuery) | Actualiza `conversaciones_estado` |
| PG Upsert Cliente | `n8n-nodes-base.postgres` (op: executeQuery) | INSERT ON CONFLICT para `clientes` |
| PG Insert Turno | `n8n-nodes-base.postgres` (op: insert) | Solo cuando se confirma un turno |
| PG Insert Log | `n8n-nodes-base.postgres` (op: insert) | Opcional — registra el intercambio |

**Buenas prácticas:**
- Siempre actualizá `conversaciones_estado` al final de cada turno de conversación,
  incluso si no hubo cambio de paso. El campo `actualizado_en` es útil para
  detectar conversaciones abandonadas.
- El log de conversación es opcional pero recomendado en entornos de salud
  para auditoría. Guardá solo el contenido necesario; nunca datos sensibles
  en logs de n8n (usar solo Postgres para eso).

### 3.9 Convenciones de nomenclatura de nodos

Usá nombres descriptivos y consistentes para facilitar el mantenimiento:

```
Webhook WA              → entrada del webhook
Responder 200 OK        → respuesta temprana
IF Mensaje Válido       → filtro de tipo de evento
Normalizar              → normalización del chat_id
Switch Tipo Msg         → bifurcación por tipo
Transcribir Audio       → Whisper
Analizar Imagen         → GPT-4 Vision
Merge Tipo              → convergencia de tipos
Redis Push Msg          → debounce push
Redis Set ID            → debounce id
Wait 4s                 → espera debounce
Redis Get ID            → verificación debounce
IF Debounce             → control de debounce
Redis Read Msgs         → lectura de cola
Redis Delete            → limpieza de cola
Concat Mensajes         → unión de mensajes
PG Read Estado          → lectura de estado
IF Cliente Nuevo        → bifurcación nuevo/recurrente
PG Init Cliente         → inicialización
PG Load Historial       → carga de contexto
Merge Estado            → convergencia de estado
AI Agent                → agente conversacional
OpenAI [Nombre]         → modelo de lenguaje
Parse Output            → parseo de respuesta del agente
IF Derivar Humano       → detección de derivación
Split Mensajes          → fragmentación
Loop Envío              → iteración de envío
Send WA                 → envío a WhatsApp
Wait Tipeo              → pausa entre mensajes
PG Update Estado        → actualización de estado
PG Upsert Cliente       → guardado de cliente
PG Insert Turno         → guardado de turno
PG Insert Log           → log de conversación
```

---

## 4. Principios de diseño

### P1 — Arquitectura híbrida: n8n para el flujo, IA para el lenguaje

**Regla:** La lógica de flujo (qué paso sigue a cuál, qué validaciones se aplican)
va en nodos determinísticos. La IA procesa solo lo que requiere comprensión
de lenguaje natural.

**Por qué:** La IA es cara, lenta y no determinística. Usarla para decisiones
que se pueden resolver con un IF es desperdiciar recursos y agregar fragilidad.
Un IF que verifica si el input es "1", "2" o "3" nunca va a alucinar.
Un AI Agent que intenta hacer lo mismo, sí puede.

**En la práctica:**
- ✅ IA: entender "el miércoles por la tarde si puede ser"
- ✅ IA: recolectar motivo de consulta en texto libre
- ❌ IA: verificar que el DNI tiene 7 u 8 dígitos
- ❌ IA: decidir si el cliente eligió la opción 1 del menú

### P2 — Estado en la base de datos, no en la memoria del AI

**Regla:** El estado de la conversación (paso actual, datos recolectados, flujo activo)
se persiste en PostgreSQL y se inyecta en el prompt como contexto. No dependas
de la memoria de chat del AI Agent para recordar en qué paso está el cliente.

**Por qué:** La memoria de chat del AI es volátil (se pierde si el workflow se reinicia),
limitada (hay un límite de tokens), y difícil de auditar. Postgres te da persistencia,
auditabilidad y control total. Además, permite que el cliente retome la conversación
horas o días después exactamente donde la dejó.

### P3 — Validaciones determinísticas en nodos

**Regla:** Toda validación que se pueda expresar como una expresión regular,
una comparación de string, o una verificación de formato, va en un nodo IF o Code,
nunca en el AI Agent.

**Ejemplos concretos:**
- DNI numérico: `/^\d{7,8}$/` → IF node
- Opción de menú 1/2/3: comparación exacta → IF node
- Email válido: regex estándar → Code node
- Fecha en formato DD/MM/AAAA: regex → Code node
- "¿Es un número de teléfono?" → Code node

Reservá el AI para cuando el formato es libre o ambiguo.

### P4 — Respuestas como templates, no generadas por IA

**Regla:** Los mensajes al usuario que tienen estructura fija (bienvenida, confirmación
de turno, listado de opciones) son templates con variables, no texto generado por IA.

**Por qué:** Los templates son 100% predecibles, no alucinan, son más rápidos
(no pasan por el modelo) y son más fáciles de modificar cuando el cliente quiere
cambiar una palabra.

**Cuándo sí usar IA para generar texto:** Cuando la respuesta necesita adaptarse
al contexto específico del mensaje (el cliente está confundido, enojado, hizo
una pregunta abierta que no está en los templates).

### P5 — Separación de responsabilidades entre nodos

**Regla:** Cada nodo hace una cosa. Un Code node gigante que extrae datos,
valida, arma la respuesta y actualiza el estado es un problema de mantenimiento.

**Señales de que un nodo hace demasiado:**
- El Code node tiene más de 50 líneas
- El nombre del nodo sería algo como "Hacer todo"
- Cambiar una validación implica tocar código de otras partes del flujo

**En la práctica:** Si un Code node mezcla extracción, validación y formateo,
separalo en tres nodos con nombres claros.

### P6 — Resiliencia explícita

**Regla:** Manejá los errores de forma explícita. Si un paso puede fallar
(llamada a API externa, consulta a BD), agregá un camino de error que le informe
al usuario de forma clara y no deje el estado de la conversación corrupto.

**Mínimo recomendado:**
- Si falla la llamada a la API de WhatsApp para enviar: loguear y reintentar una vez.
- Si falla la consulta a Postgres: avisar al usuario "estamos teniendo un problema técnico,
  intentá de nuevo en un momento" y loguear el error.
- Si el AI Agent devuelve algo que no podés parsear: tener un fallback con
  una respuesta genérica + log del output roto.

### P7 — Respetar los límites del rol del bot

**Regla:** El bot es administrativo, no profesional. No da consejos especializados
(médicos, legales, nutricionales, financieros). Cuando el cliente pide algo fuera
del alcance, deriva a humano con un mensaje claro.

**Por qué:** Además del riesgo legal (un bot médico que da un diagnóstico incorrecto),
hay un problema de confianza: si el bot intenta responder algo que no sabe, pierde
credibilidad. Es mejor decir "eso te lo responde [PROFESIONAL] directamente"
que inventar una respuesta.

**Implementación:** El system prompt debe listar explícitamente qué preguntas
el bot NO debe responder y qué decir en esos casos.

### P8 — Escalabilidad por parametrización

**Regla:** El bot debe poder replicarse para otro cliente cambiando solo
el system prompt, las tablas de configuración en BD y las credenciales de API.
No la arquitectura.

**Por qué:** Si cada cliente requiere reconstruir el workflow desde cero,
el negocio no escala. La arquitectura de este template es la base reutilizable;
lo específico del cliente va en variables.

**En la práctica:** Evitá hardcodear el nombre del negocio, los servicios,
o los mensajes de respuesta en los nodos. Guardá esa información en una tabla
de configuración en Postgres o como variables de entorno del workflow.

---

## 5. Esquema base de PostgreSQL

Estas tablas cubren los casos de uso más comunes. Adaptá agregando columnas
o tablas según el briefing del cliente. El campo `datos_extra JSONB` en las tablas
principales permite agregar información sin alterar el esquema.

```sql
-- ================================================================
-- BOT DE TURNOS — ESQUEMA BASE
-- Una base de datos por cliente (aislamiento total)
-- ================================================================

-- ----------------------------------------------------------------
-- CLIENTES
-- Registro de contactos que interactuaron con el bot
-- ----------------------------------------------------------------
CREATE TABLE clientes (
    id              SERIAL          PRIMARY KEY,
    telefono        VARCHAR(20)     UNIQUE NOT NULL,
    nombre          VARCHAR(100),
    datos_extra     JSONB           NOT NULL DEFAULT '{}',
    -- Ejemplos de datos_extra según negocio:
    -- { "dni": "12345678", "email": "x@y.com", "obra_social": "OSDE" }
    -- { "fecha_nacimiento": "1985-03-15", "sexo": "F" }
    creado_en       TIMESTAMPTZ     NOT NULL DEFAULT NOW(),
    actualizado_en  TIMESTAMPTZ     NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_clientes_telefono ON clientes (telefono);

-- ----------------------------------------------------------------
-- TURNOS
-- Cada turno agendado, confirmado, cancelado o completado
-- ----------------------------------------------------------------
CREATE TABLE turnos (
    id              SERIAL          PRIMARY KEY,
    cliente_id      INTEGER         REFERENCES clientes(id) ON DELETE SET NULL,
    telefono        VARCHAR(20)     NOT NULL,  -- redundante pero útil para queries rápidas
    profesional     VARCHAR(100),
    tipo_servicio   VARCHAR(100),
    fecha_hora      TIMESTAMPTZ,
    duracion_min    INTEGER,
    estado          VARCHAR(20)     NOT NULL DEFAULT 'pendiente',
    -- Estados posibles: pendiente, confirmado, cancelado, completado, no_asistio
    notas           TEXT,
    datos_extra     JSONB           NOT NULL DEFAULT '{}',
    -- Ejemplos de datos_extra:
    -- { "motivo": "dolor de cabeza recurrente", "derivado_por": "Dr. García" }
    -- { "servicio_especifico": "corte + color", "precio_acordado": 3500 }
    creado_en       TIMESTAMPTZ     NOT NULL DEFAULT NOW(),
    actualizado_en  TIMESTAMPTZ     NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_turnos_telefono    ON turnos (telefono);
CREATE INDEX idx_turnos_fecha_hora  ON turnos (fecha_hora);
CREATE INDEX idx_turnos_estado      ON turnos (estado);
CREATE INDEX idx_turnos_profesional ON turnos (profesional);

-- ----------------------------------------------------------------
-- CONVERSACIONES_ESTADO
-- Una fila por número de teléfono — estado actual de la conversación
-- ----------------------------------------------------------------
CREATE TABLE conversaciones_estado (
    telefono            VARCHAR(20)     PRIMARY KEY,
    paso_actual         VARCHAR(100),   -- ej: 'esperando_nombre', 'confirmando_turno', 'menu'
    camino              VARCHAR(50),    -- ej: 'nuevo_turno', 'cancelacion', 'consulta', 'idle'
    datos_recolectados  JSONB           NOT NULL DEFAULT '{}',
    -- Todo lo que el bot fue recolectando en el flujo actual:
    -- { "nombre": "María", "servicio": "consulta", "fecha_preferida": "2024-03-15" }
    ultimo_turno_id     INTEGER         REFERENCES turnos(id) ON DELETE SET NULL,
    debounce_id         VARCHAR(60),    -- UUID del último mensaje (usado por Redis debounce)
    actualizado_en      TIMESTAMPTZ     NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_conv_estado_camino       ON conversaciones_estado (camino);
CREATE INDEX idx_conv_estado_actualizado  ON conversaciones_estado (actualizado_en DESC);

-- ----------------------------------------------------------------
-- HORARIOS_BASE
-- Disponibilidad semanal por profesional
-- ----------------------------------------------------------------
CREATE TABLE horarios_base (
    id              SERIAL          PRIMARY KEY,
    profesional     VARCHAR(100),   -- NULL = aplica a todos
    dia_semana      SMALLINT        NOT NULL CHECK (dia_semana BETWEEN 0 AND 6),
    -- 0=lunes, 1=martes, 2=miércoles, 3=jueves, 4=viernes, 5=sábado, 6=domingo
    hora_inicio     TIME            NOT NULL,
    hora_fin        TIME            NOT NULL,
    activo          BOOLEAN         NOT NULL DEFAULT TRUE
);

-- Ejemplo de datos iniciales:
-- INSERT INTO horarios_base (profesional, dia_semana, hora_inicio, hora_fin)
-- VALUES ('Dr. García', 0, '09:00', '13:00'),  -- lunes mañana
--        ('Dr. García', 0, '15:00', '19:00'),  -- lunes tarde
--        ('Dr. García', 2, '09:00', '13:00');  -- miércoles mañana

-- ----------------------------------------------------------------
-- BLOQUEOS_AGENDA
-- Días/rangos donde no hay atención (vacaciones, feriados, etc.)
-- ----------------------------------------------------------------
CREATE TABLE bloqueos_agenda (
    id              SERIAL          PRIMARY KEY,
    profesional     VARCHAR(100),   -- NULL = bloquea a todos
    fecha_inicio    TIMESTAMPTZ     NOT NULL,
    fecha_fin       TIMESTAMPTZ     NOT NULL,
    motivo          VARCHAR(200)    -- "Vacaciones julio", "Feriado nacional", etc.
);

CREATE INDEX idx_bloqueos_fechas ON bloqueos_agenda (fecha_inicio, fecha_fin);

-- ----------------------------------------------------------------
-- LOGS_CONVERSACION (opcional)
-- Registro de cada mensaje enviado y recibido
-- Útil para auditoría en entornos de salud y para debugging
-- ----------------------------------------------------------------
CREATE TABLE logs_conversacion (
    id              BIGSERIAL       PRIMARY KEY,
    telefono        VARCHAR(20)     NOT NULL,
    rol             VARCHAR(20)     NOT NULL,  -- 'user', 'assistant', 'system'
    contenido       TEXT            NOT NULL,
    tipo_mensaje    VARCHAR(20),               -- 'text', 'audio', 'image'
    metadatos       JSONB,                     -- token_count, model, latency_ms, etc.
    creado_en       TIMESTAMPTZ     NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_logs_telefono    ON logs_conversacion (telefono);
CREATE INDEX idx_logs_creado_en   ON logs_conversacion (creado_en DESC);

-- ----------------------------------------------------------------
-- CONFIGURACION (opcional pero recomendado para P8 — escalabilidad)
-- Parámetros del bot almacenados en BD para cambiarlos sin tocar el workflow
-- ----------------------------------------------------------------
CREATE TABLE configuracion (
    clave       VARCHAR(100)    PRIMARY KEY,
    valor       TEXT            NOT NULL,
    descripcion VARCHAR(300)
);

-- Ejemplos:
-- INSERT INTO configuracion VALUES
--   ('nombre_negocio',    'Consultorio Dr. García',      'Nombre del negocio para mensajes'),
--   ('telefono_humano',   '+54 9 11 1234-5678',           'WhatsApp al que derivar'),
--   ('max_turnos_activos', '2',                           'Máximo de turnos por cliente');
```

**Nota sobre extensibilidad:** Para agregar datos específicos del negocio
(obra social, número de registro, fecha de nacimiento), usá el campo `datos_extra JSONB`
en `clientes` o `turnos` antes de agregar columnas nuevas. Las columnas nuevas
solo valen la pena cuando el campo se usa en filtros frecuentes o joins.

---

## 6. Patrones de prompting para el AI Agent

### 6.1 Estructura recomendada del system prompt

El system prompt tiene seis bloques fijos en este orden:

```
1. ROL Y NEGOCIO        → quién es el bot y dónde trabaja
2. SERVICIOS Y HORARIOS → qué puede ofrecer
3. REGLAS CRÍTICAS      → qué NO puede hacer y cómo manejar excepciones
4. TONO                 → cómo habla
5. DATOS A RECOLECTAR   → qué información necesita y en qué formato responderla
6. CONTEXTO ACTUAL      → estado del cliente inyectado desde Postgres (dinámico)
```

### 6.2 Template parametrizable

```
Sos [NOMBRE_BOT], el asistente virtual de [NOMBRE_NEGOCIO].
[NOMBRE_NEGOCIO] es [DESCRIPCION_NEGOCIO] ubicado en [DIRECCION].

SERVICIOS DISPONIBLES:
[LISTA_SERVICIOS]
Ejemplo:
- Consulta inicial: 30 minutos
- Control: 20 minutos
- Derivación urgente: según disponibilidad

PROFESIONALES QUE ATIENDEN:
[LISTA_PROFESIONALES]

HORARIOS DE ATENCIÓN:
[HORARIOS_TEXTO]
Ejemplo:
- Lunes a viernes: 9:00 a 13:00 y 15:00 a 19:00
- Sábados: 9:00 a 12:00

INFORMACIÓN ADICIONAL QUE PODÉS DAR:
[INFO_ADICIONAL_AUTORIZADA]
Ejemplo: precios, formas de pago, dirección exacta, parking disponible.

REGLAS CRÍTICAS — NUNCA LAS VIOLES:
- Tu rol es EXCLUSIVAMENTE administrativo. No sos [ROL_PROFESIONAL].
- No dés consejos [TIPO_CONSEJO]. Si el cliente pregunta algo [TIPO_PREGUNTA_EXCLUIDA],
  decí exactamente: "[MENSAJE_DERIVACION_PROFESIONAL]"
- Si el cliente quiere hablar con una persona, decí: "[MENSAJE_DERIVACION_HUMANO]"
- Derivás a humano cuando: [CONDICIONES_DERIVACION]

TONO:
[DESCRIPCION_TONO]
Usá [TRATAMIENTO] (vos/tú/usted). Ejemplo de respuesta correcta:
"[EJEMPLO_RESPUESTA]"

DATOS QUE RECOLECTÁS EN ESTE FLUJO:
[DESCRIPCION_DATOS_A_RECOLECTAR]
Cuando tenés todos los datos necesarios, respondé EXACTAMENTE con este JSON y nada más:
[ESTRUCTURA_JSON_ESPERADA]
Si falta algún dato, hacé UNA sola pregunta para obtenerlo.

CONTEXTO ACTUAL DEL CLIENTE:
={{ JSON.stringify($json.estado_cliente) }}
```

### 6.3 Ejemplo resuelto — Centro de estética "Lumina"

```
Sos Lumi, la asistente virtual de Lumina Centro de Estética.
Lumina es un centro de estética profesional ubicado en Av. Santa Fe 2340, piso 3, CABA.

SERVICIOS DISPONIBLES:
- Depilación láser (zona chica): 30 minutos
- Depilación láser (zona grande): 45 minutos
- Tratamiento facial hydrafacial: 60 minutos
- Masaje relajante: 50 minutos
- Lifting de pestañas: 45 minutos

PROFESIONALES QUE ATIENDEN:
- Lic. Valeria Romero (especialista en láser y faciales)
- Lic. Carla Méndez (masajes y lifting)
Nota: ambas están disponibles según el servicio elegido.

HORARIOS DE ATENCIÓN:
- Lunes a viernes: 10:00 a 20:00
- Sábados: 10:00 a 15:00
- Domingos: cerrado

INFORMACIÓN ADICIONAL QUE PODÉS DAR:
- Precios: entre $8.000 y $25.000 según el servicio (decile que consulte por el específico)
- Formas de pago: efectivo, transferencia, débito (no crédito)
- Hay lugar para estacionar en el edificio (primeras 2 horas gratis con validación)
- WhatsApp para consultas: +54 9 11 5555-1234

REGLAS CRÍTICAS:
- Tu rol es EXCLUSIVAMENTE administrativo. No sos estética ni médica.
- No des recomendaciones sobre qué tratamiento es mejor para la piel del cliente.
  Si pregunta, decí exactamente: "Eso te lo puede orientar mejor Valeria o Carla
  en la primera consulta. ¿Querés que te agendemos una evaluación?"
- Si el cliente quiere hablar con alguien del equipo, decí:
  "Podés escribirnos directamente a este mismo WhatsApp y en horario de atención
  te responde una de nuestras especialistas."
- Derivás a humano cuando: el cliente tiene una queja, pide un descuento especial,
  o la consulta excede lo que podés resolver con los datos que tenés.

TONO:
Cálido, profesional y cercano. Usá voseo. Evitá tecnicismos.
No uses emojis en exceso (máximo uno por mensaje, solo si suma). Sin signos de admiración múltiples.
Ejemplo de respuesta correcta: "¡Hola! Bienvenida a Lumina. ¿En qué te puedo ayudar hoy?"

DATOS QUE RECOLECTÁS PARA UN TURNO NUEVO:
1. Nombre completo de la cliente
2. Servicio que quiere sacar
3. Fecha y horario de preferencia (pueden ser varias opciones)
Cuando tenés los tres datos, respondé EXACTAMENTE con este JSON y nada más:
{
  "completo": true,
  "nombre": "...",
  "servicio": "...",
  "fecha_preferida": "...",
  "alternativas": ["...", "..."]
}
Si falta algún dato, hacé UNA sola pregunta para obtenerlo.

CONTEXTO ACTUAL DEL CLIENTE:
={{ JSON.stringify($json.estado_cliente) }}
```

### 6.4 Guía de placeholders importantes

| Placeholder | Valores que tienen sentido |
|-------------|---------------------------|
| `[NOMBRE_BOT]` | Nombre propio simple: "Lumi", "Max", "Sofia". Evitar "Bot" o el nombre del negocio directamente. |
| `[ROL_PROFESIONAL]` | "médico/a", "estética", "nutricionista", "abogado/a" — el tipo de profesional que NO es el bot. |
| `[TIPO_CONSEJO]` | "médicos ni de salud", "nutricionales", "legales" — el tipo de consejo que el bot nunca da. |
| `[TRATAMIENTO]` | Voseo (Argentina/Uruguay), tuteo (España/México), usted (formal). Define UNO y sé consistente. |
| `[MENSAJE_DERIVACION_HUMANO]` | Mensaje exacto que el bot dirá. Debe incluir cómo contactarlos: "Podés escribirnos a este mismo WhatsApp y en horario de atención te responde nuestro equipo." |
| `[CONDICIONES_DERIVACION]` | Lista concreta: quejas, urgencias médicas, pedidos de descuento, más de 3 intentos fallidos de reserva. |
| `[ESTRUCTURA_JSON_ESPERADA]` | JSON con todos los campos que el Code node que sigue espera recibir. Incluyé `"completo": true` como señal de que el flujo terminó. |

---

## 7. Patrones de decisión: nodo vs IA vs híbrido

| Tarea | Dónde va | Por qué |
|-------|----------|---------|
| Verificar que el DNI sea numérico de 7–8 dígitos | Nodo IF (regex) | Determinístico, sin ambigüedad |
| Verificar que el usuario eligió la opción 1, 2 o 3 | Nodo IF (comparación exacta) | Validación simple, cero posibilidad de error |
| Parsear "el próximo jueves a la tarde" | IA + Code (parseo del JSON de salida) | Requiere interpretación de lenguaje natural |
| Entender "quiero cancelar el del viernes" | IA | Lenguaje natural + contexto del historial |
| Calcular próximos slots disponibles en la agenda | Code node (algoritmo) | Lógica determinística sobre datos de BD |
| Generar el texto de confirmación de turno | Template + Code node | Formato fijo, variables conocidas |
| Manejar "me confundí, quería decir otra cosa" | IA (con contexto del estado) | Excepción conversacional |
| Detectar si el cliente está derivando a una urgencia | IA + IF de confirmación | IA detecta la intención; IF verifica el output |
| Validar formato de email | Nodo Code (regex) | Formato estándar, sin ambigüedad |
| Elegir qué servicio recomendar según los síntomas | ❌ No lo hace el bot | Fuera del alcance — derivar a profesional |
| Formatear mensaje de bienvenida con nombre del cliente | Template con variable `{{ $json.nombre }}` | Estructura fija, solo cambia la variable |
| Entender si el cliente está enojado o frustrado | IA (detección de tono) | Requiere interpretación contextual |
| Decidir si hay disponibilidad en una fecha dada | Code node (query a BD) | Determinístico sobre datos conocidos |
| Armar el JSON de datos recolectados para guardar en BD | Code node (parseo del output IA) | El AI devuelve JSON; el Code node lo valida y sanitiza |

**Regla de oro:** Si podés expresarlo como `if (x === y)`, va en un nodo.
Si necesitás entender lo que el humano quiso decir, va en la IA.

---

## 8. Checklist de implementación

Verificá cada punto antes de entregar el bot al cliente.

### Funcionalidad core
- [ ] El webhook recibe mensajes y responde 200 OK antes de procesar
- [ ] El debounce funciona: si el usuario manda 3 mensajes en 2 segundos, el bot
      procesa los 3 juntos como uno
- [ ] El estado del cliente se guarda en Postgres y se recupera correctamente
      entre conversaciones (incluso horas o días después)
- [ ] El flujo de cliente nuevo funciona (primera vez que escribe)
- [ ] El flujo de cliente recurrente carga el historial correctamente
- [ ] El AI Agent produce el JSON esperado en todos los pasos de recolección
- [ ] Los mensajes al usuario llegan fragmentados con pausa entre ellos

### Límites del bot
- [ ] El bot no da consejos fuera de su rol (probalo preguntando algo profesional)
- [ ] La derivación a humano se activa cuando corresponde y da el mensaje correcto
- [ ] Si el usuario manda algo completamente fuera de contexto, el bot responde
      con gracia (no queda en loop ni responde algo absurdo)

### Datos y persistencia
- [ ] Los datos del cliente se guardan correctamente en `clientes`
- [ ] Los turnos se guardan en `turnos` con todos los campos requeridos
- [ ] El estado en `conversaciones_estado` se actualiza en todos los caminos
      del flujo (incluyendo los caminos de error)
- [ ] No hay datos sensibles hardcodeados en los nodos de n8n
      (credenciales, tokens, nombres de BD)

### Encoding y formato
- [ ] Los mensajes en español tienen todos los acentos correctos en producción
      (probar con un mensaje que dispare cada texto de respuesta)
- [ ] Los mensajes largos se dividen correctamente y no se cortan en el medio
      de una palabra o frase
- [ ] Los caracteres especiales de WhatsApp (negrita con `*texto*`, etc.)
      se muestran correctamente si se usan

### Técnico
- [ ] Las credenciales de Postgres, Redis y WhatsApp API están configuradas
      como credenciales de n8n (no hardcodeadas en nodos)
- [ ] El workflow tiene un nombre descriptivo y está desactivado hasta
      que el cliente lo verifique
- [ ] Hay al menos un backup del workflow exportado como JSON antes de activar
- [ ] Los errores tienen manejo explícito (el usuario recibe un mensaje, no silencio)

---

## 9. Consideraciones legales y de privacidad

### Ley 25.326 (Protección de datos personales — Argentina)

El bot recolecta datos personales. El cliente (el negocio) es responsable de:
- **Informar al usuario** que sus datos se almacenan (puede ser en el mensaje de bienvenida).
- **Permitir el acceso, corrección y eliminación** de los datos a pedido del usuario.
- **No compartir los datos** con terceros sin consentimiento.

Recomendación práctica: incluir en el primer mensaje del bot una línea breve como:
*"Al interactuar con este asistente, aceptás que tus datos se usen para gestionar
tu turno. Podés solicitar su eliminación escribiéndonos."*

### Consentimiento y uso de WhatsApp Business API

El usuario inicia la conversación. Eso constituye consentimiento implícito para
recibir mensajes en respuesta. Sin embargo:
- No mandar mensajes fuera del contexto de la conversación activa sin opt-in explícito.
- Los mensajes de seguimiento (recordatorio de turno, etc.) requieren opt-in explícito
  y usar plantillas (templates) aprobadas por Meta.

### Entornos de salud — secreto profesional

Si el cliente es un profesional de la salud (médico, psicólogo, nutricionista, etc.):
- Los datos recolectados pueden constituir información de salud protegida por secreto
  profesional.
- **No guardar transcripciones completas** de las conversaciones en `logs_conversacion`
  a menos que sea estrictamente necesario y el usuario lo acepte explícitamente.
- Los campos de `datos_extra` en `clientes` y `turnos` que contengan datos de salud
  deben estar en una BD con acceso restringido (no accesible por el equipo de desarrollo).
- Considerar encriptación de columnas sensibles en producción.
- Evaluar si el bot necesita certificación o política de privacidad especial
  según la jurisdicción.

### Retención de datos

Definir con el cliente una política de retención:
- ¿Cuánto tiempo se guardan los turnos cancelados?
- ¿Se borran los datos de clientes que no volvieron en X meses?
- ¿Se guardan los logs de conversación y por cuánto tiempo?

Implementar una tarea programada (n8n Cron o PostgreSQL job) para la limpieza
automática según la política acordada.

### Responsabilidad del bot

Documentar claramente en el contrato con el cliente que:
- El bot es una herramienta administrativa, no profesional.
- El cliente es responsable de revisar y confirmar los turnos agendados por el bot.
- Cualquier error en la agenda (turno duplicado, horario incorrecto) es responsabilidad
  del proceso del cliente, no del bot.

---

*Versión 1.0 — Template de arquitectura para bots de WhatsApp de turnos en n8n*
*Revisá y actualizá este archivo cuando incorpores patrones nuevos que valga la pena documentar.*
