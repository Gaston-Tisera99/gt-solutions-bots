
# =============================================================
# Dr. Laplagne - Hibrido: Build & POST to n8n
# CREATE TABLE embedded in Debounce Write (IF NOT EXISTS)
# =============================================================

$apiUrl = $env:N8N_API_URL
$apiKey = $env:N8N_API_KEY
$h = @{ 'X-N8N-API-KEY' = $apiKey; 'Content-Type' = 'application/json' }

$PG_CRED = [ordered]@{ postgres = [ordered]@{ id = '0wC0jD2k8cHDUewd'; name = 'Postgres account' } }
$OAI_CRED = [ordered]@{ openAiApi = [ordered]@{ id = 'YwyRXe1ygLuOEcrz'; name = 'OpenAI account' } }

# ---------------------------------------------------------------
# SQL STRINGS
# ---------------------------------------------------------------

$SQL_DEBOUNCE = @'
CREATE TABLE IF NOT EXISTS conversaciones_estado (
    telefono            VARCHAR(20)  PRIMARY KEY,
    camino              SMALLINT     CHECK (camino IN (1, 2, 3)),
    paso_actual         VARCHAR(100),
    datos_recolectados  JSONB        NOT NULL DEFAULT '{}',
    debounce_id         VARCHAR(60),
    updated_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_conv_updated ON conversaciones_estado (updated_at DESC);
INSERT INTO conversaciones_estado (telefono, debounce_id, updated_at)
VALUES ($1, gen_random_uuid()::text, NOW())
ON CONFLICT (telefono) DO UPDATE SET debounce_id = gen_random_uuid()::text, updated_at = NOW()
RETURNING debounce_id;
'@

$SQL_READ_ESTADO = @'
SELECT COALESCE(paso_actual, '') AS paso_actual,
       COALESCE(camino, 0)::int AS camino,
       COALESCE(datos_recolectados, '{}') AS datos_recolectados,
       debounce_id
FROM conversaciones_estado
WHERE telefono = $1;
'@

$SQL_INICIO = @'
INSERT INTO conversaciones_estado (telefono, paso_actual, camino, datos_recolectados, updated_at)
VALUES ($1, 'esperando_opcion', NULL, '{}', NOW())
ON CONFLICT (telefono) DO UPDATE SET
  paso_actual = 'esperando_opcion', camino = NULL,
  datos_recolectados = '{}', updated_at = NOW()
RETURNING '¡Hola! Soy el asistente del consultorio del Dr. Laplagne, hematólogo.' ||
  chr(10) || chr(10) ||
  '¿En qué puedo ayudarte?' || chr(10) ||
  '1. Primera vez / Derivación' || chr(10) ||
  '2. Turno de control' || chr(10) ||
  '3. Receta o consulta' || chr(10) || chr(10) ||
  'Escribí el número de tu opción.' AS output;
'@

$SQL_MENU_UPDATE = @'
UPDATE conversaciones_estado
SET paso_actual = $2, camino = $3, updated_at = NOW()
WHERE telefono = $1
RETURNING '¿Cuál es tu nombre completo?' AS output;
'@

$SQL_COLLECT_UPDATE = @'
UPDATE conversaciones_estado
SET paso_actual = $2, datos_recolectados = $3::jsonb, updated_at = NOW()
WHERE telefono = $1
RETURNING '{{ $json.output }}' AS output;
'@

$SQL_TYPE_UPDATE = @'
UPDATE conversaciones_estado
SET paso_actual = $2, datos_recolectados = $3::jsonb, updated_at = NOW()
WHERE telefono = $1
RETURNING '{{ $json.output }}' AS output;
'@

$SQL_C1_UPDATE = @'
UPDATE conversaciones_estado
SET paso_actual = 'c1_esperando_estudios', datos_recolectados = $2::jsonb, updated_at = NOW()
WHERE telefono = $1
RETURNING '¡Gracias! ¿Tenés estudios o análisis previos relacionados? Si tenés, comentalo o enviá una foto. Si no tenés, escribí "no".' AS output;
'@

$SQL_C1_FINAL = @'
WITH p AS (
  INSERT INTO pacientes (telefono, nombre, dni, obra_social, tipo_paciente)
  VALUES ($1, $2, $3, $4, 'primera_vez')
  ON CONFLICT (telefono) DO UPDATE SET
    nombre = EXCLUDED.nombre, dni = EXCLUDED.dni,
    obra_social = EXCLUDED.obra_social, tipo_paciente = 'primera_vez'
),
s AS (
  INSERT INTO solicitudes_primera_vez (paciente_telefono, motivo_derivacion)
  VALUES ($1, $5)
),
r AS (
  UPDATE conversaciones_estado
  SET paso_actual = NULL, camino = NULL, datos_recolectados = '{}',
      debounce_id = NULL, updated_at = NOW()
  WHERE telefono = $1
)
SELECT '¡Gracias! Tu solicitud fue registrada. El Dr. Laplagne va a revisar tu caso y te va a contactar para coordinar tu primera consulta. Ante cualquier duda podés escribirnos.' AS output;
'@

$SQL_C2_HORARIOS = @'
WITH horarios AS (
  SELECT to_char(hb.hora, 'HH24:MI') AS hora
  FROM horarios_base hb
  WHERE hb.dia_semana = EXTRACT(DOW FROM $2::date)
    AND hb.activo
    AND hb.hora NOT IN (
      SELECT t.hora FROM turnos_v2 t
      WHERE t.fecha = $2::date AND t.estado = 'confirmado'
    )
    AND NOT EXISTS (
      SELECT 1 FROM bloqueos_agenda ba
      WHERE $2::date BETWEEN ba.fecha_desde AND ba.fecha_hasta
        AND (ba.hora_desde IS NULL OR hb.hora >= ba.hora_desde)
        AND (ba.hora_hasta IS NULL OR hb.hora < ba.hora_hasta)
    )
  ORDER BY hb.hora
),
hay AS (SELECT COUNT(*) AS n FROM horarios),
upd AS (
  UPDATE conversaciones_estado
  SET
    paso_actual = CASE WHEN (SELECT n FROM hay) > 0 THEN 'c2_eligiendo_horario' ELSE paso_actual END,
    datos_recolectados = CASE WHEN (SELECT n FROM hay) > 0
      THEN datos_recolectados || jsonb_build_object('fecha_preferida', $2)
      ELSE datos_recolectados END,
    updated_at = NOW()
  WHERE telefono = $1
)
SELECT CASE
  WHEN (SELECT n FROM hay) = 0 THEN
    'No hay horarios disponibles para el ' || to_char($2::date, 'DD/MM/YYYY') ||
    '. Elegí otra fecha (lunes a viernes).'
  ELSE
    'Horarios disponibles para el ' || to_char($2::date, 'DD/MM/YYYY') || ':' || chr(10) ||
    (SELECT string_agg('• ' || hora, chr(10) ORDER BY hora) FROM horarios) ||
    chr(10) || chr(10) || 'Escribí el horario que preferís (formato HH:MM).'
END AS output
FROM hay;
'@

$SQL_C2_FINAL = @'
WITH p AS (
  INSERT INTO pacientes (telefono, nombre, dni, obra_social, tipo_paciente)
  VALUES ($1, $2, $3, $4, 'control')
  ON CONFLICT (telefono) DO UPDATE SET
    nombre = EXCLUDED.nombre, dni = EXCLUDED.dni,
    obra_social = EXCLUDED.obra_social, tipo_paciente = 'control'
),
t AS (
  INSERT INTO turnos_v2 (paciente_telefono, fecha, hora, tipo_consulta)
  VALUES ($1, $5::date, $6::time, $7)
),
r AS (
  UPDATE conversaciones_estado
  SET paso_actual = NULL, camino = NULL, datos_recolectados = '{}',
      debounce_id = NULL, updated_at = NOW()
  WHERE telefono = $1
)
SELECT '¡Listo! Tu turno está confirmado para el ' || to_char($5::date, 'DD/MM/YYYY') ||
  ' a las ' || $6 ||
  '. El Dr. Laplagne te espera. Ante cualquier consulta podés escribirnos.' AS output;
'@

$SQL_C3_FOTO = @'
UPDATE conversaciones_estado
SET paso_actual = 'c3_esperando_orden', datos_recolectados = $2::jsonb, updated_at = NOW()
WHERE telefono = $1
RETURNING '¿Tenés alguna orden médica de tu obra social para adjuntar? Es necesaria para procesar el pedido. Si no tenés, escribí "no".' AS output;
'@

$SQL_C3_DESC = @'
UPDATE conversaciones_estado
SET paso_actual = 'c3_esperando_orden', datos_recolectados = $2::jsonb, updated_at = NOW()
WHERE telefono = $1
RETURNING '¡Gracias! Registramos tu descripción. ¿Tenés una orden médica de tu obra social para adjuntar? Si no tenés, escribí "no".' AS output;
'@

$SQL_C3_FINAL = @'
WITH p AS (
  INSERT INTO pacientes (telefono, nombre, dni, obra_social, tipo_paciente)
  VALUES ($1, $2, $3, 'particular', COALESCE($4, 'control'))
  ON CONFLICT (telefono) DO UPDATE SET
    nombre = EXCLUDED.nombre, dni = EXCLUDED.dni
),
rc AS (
  INSERT INTO recetas_consultas (paciente_telefono, tipo, descripcion)
  VALUES ($1, $5, NULLIF($6, ''))
),
r AS (
  UPDATE conversaciones_estado
  SET paso_actual = NULL, camino = NULL, datos_recolectados = '{}',
      debounce_id = NULL, updated_at = NOW()
  WHERE telefono = $1
)
SELECT '¡Gracias! Tu pedido fue registrado. El Dr. Laplagne va a revisarlo y te contactará a la brevedad. Recordá que sin la orden médica de tu obra social el Dr. no puede procesar el pedido.' AS output;
'@

# ---------------------------------------------------------------
# CODE STRINGS
# ---------------------------------------------------------------

$CODE_COLLECT = @'
const PASOS = {
  c1_pidiendo_nombre:      { v: esNombre, f: 'nombre',      s: 'c1_pidiendo_dni',         ok: '¿Cuál es tu DNI?', err: 'Ingresá tu nombre completo (solo letras).' },
  c2_pidiendo_nombre:      { v: esNombre, f: 'nombre',      s: 'c2_pidiendo_dni',         ok: '¿Cuál es tu DNI?', err: 'Ingresá tu nombre completo (solo letras).' },
  c3_pidiendo_nombre:      { v: esNombre, f: 'nombre',      s: 'c3_pidiendo_dni',         ok: '¿Cuál es tu DNI?', err: 'Ingresá tu nombre completo (solo letras).' },
  c1_pidiendo_dni:         { v: esDNI,    f: 'dni',         s: 'c1_pidiendo_obra_social', ok: '¿Tenés obra social? Si no tenés, escribí "particular".', err: 'El DNI debe tener 7 u 8 dígitos.' },
  c2_pidiendo_dni:         { v: esDNI,    f: 'dni',         s: 'c2_pidiendo_obra_social', ok: '¿Tenés obra social? Si no tenés, escribí "particular".', err: 'El DNI debe tener 7 u 8 dígitos.' },
  c3_pidiendo_dni:         { v: esDNI,    f: 'dni',         s: 'c3_eligiendo_tipo',       ok: '¿Qué necesitás?\n1. Renovación de receta\n2. Consulta médica', err: 'El DNI debe tener 7 u 8 dígitos.' },
  c1_pidiendo_obra_social: { v: esTexto,  f: 'obra_social', s: 'c1_recolectando_motivo',  ok: 'Contame, ¿por qué te derivaron al Dr. Laplagne? (podés escribirlo con tus palabras)', err: '' },
  c2_pidiendo_obra_social: { v: esTexto,  f: 'obra_social', s: 'c2_eligiendo_tipo',       ok: '¿Qué tipo de turno necesitás?\n1. Solo consultorio\n2. Consultorio con laboratorio', err: '' },
};
function esNombre(t) { return t.length > 2 && /^[a-záéíóúñü\s]+$/i.test(t); }
function esDNI(t)    { return /^\d{7,8}$/.test(t); }
function esTexto(t)  { return t.trim().length > 0; }

const cfg = PASOS[$json.paso_actual];
if (!cfg) return { json: { telefono: $json.telefono, text: $json.text, paso_actual: $json.paso_actual, camino: $json.camino, datos_recolectados: $json.datos_recolectados, valid: false, output: 'No entendí tu mensaje. ¿En qué puedo ayudarte?' } };

const texto = ($json.text || '').trim();
const valido = cfg.v(texto);
const datos = { ...($json.datos_recolectados || {}), ...(valido ? { [cfg.f]: texto } : {}) };
return { json: {
  telefono: $json.telefono,
  text: $json.text,
  paso_actual: $json.paso_actual,
  camino: $json.camino,
  datos_recolectados: $json.datos_recolectados,
  valid: valido,
  output: valido ? cfg.ok : cfg.err,
  next_paso: valido ? cfg.s : $json.paso_actual,
  datos_update: JSON.stringify(datos)
}};
'@

$CODE_CHOOSE_TYPE = @'
const TIPOS = {
  c2_eligiendo_tipo: {
    map:  { '1': 'consultorio', '2': 'consultorio_laboratorio' },
    next: { '1': 'c2_pidiendo_fecha', '2': 'c2_pidiendo_fecha' },
    ok:   '¿Qué día preferís para el turno? Atendemos lunes a viernes.',
    err:  '¿Qué tipo de turno?\n1. Solo consultorio\n2. Consultorio con laboratorio'
  },
  c3_eligiendo_tipo: {
    map:  { '1': 'receta', '2': 'consulta' },
    next: { '1': 'c3_esperando_foto_cajas', '2': 'c3_recolectando_descripcion' },
    ok:   { '1': 'Enviá una foto de las cajas de los medicamentos que necesitás renovar.', '2': 'Describí brevemente tu consulta.' },
    err:  '¿Qué necesitás?\n1. Renovación de receta\n2. Consulta médica'
  }
};
const cfg = TIPOS[$json.paso_actual];
if (!cfg) return { json: { telefono: $json.telefono, text: $json.text, paso_actual: $json.paso_actual, camino: $json.camino, datos_recolectados: $json.datos_recolectados, valid: false, output: 'No entendí tu mensaje.' } };

const opcion = ($json.text || '').trim();
const valido = ['1','2'].includes(opcion);
const tipo = valido ? cfg.map[opcion] : null;
const okMsg = valido ? (typeof cfg.ok === 'object' ? cfg.ok[opcion] : cfg.ok) : cfg.err;
const datos = { ...($json.datos_recolectados || {}), ...(valido ? { tipo_elegido: tipo } : {}) };
return { json: {
  telefono: $json.telefono,
  text: $json.text,
  paso_actual: $json.paso_actual,
  camino: $json.camino,
  datos_recolectados: $json.datos_recolectados,
  valid: valido,
  output: okMsg,
  next_paso: valido ? cfg.next[opcion] : $json.paso_actual,
  datos_update: JSON.stringify(datos)
}};
'@

$CODE_MENU = @'
const t = ($json.text || '').trim();
const opts = { '1': 'c1_pidiendo_nombre', '2': 'c2_pidiendo_nombre', '3': 'c3_pidiendo_nombre' };
const cams = { '1': 1, '2': 2, '3': 3 };
const valido = ['1','2','3'].includes(t);
return { json: {
  telefono: $json.telefono,
  text: $json.text,
  paso_actual: $json.paso_actual,
  camino: $json.camino,
  datos_recolectados: $json.datos_recolectados,
  valid: valido,
  next_paso: valido ? opts[t] : $json.paso_actual,
  next_camino: valido ? cams[t] : ($json.camino || 0),
  output: valido ? '¿Cuál es tu nombre completo?' : 'Por favor escribí 1, 2 o 3 para elegir una opción.'
}};
'@

$CODE_PARSE_C1 = @'
const resp = ($json.output || '').trim();
let completo = false, motivo = '', derivacion = '';
try {
  const m = resp.match(/\{[\s\S]*\}/);
  if (m) {
    const p = JSON.parse(m[0]);
    if (p.completo === true) { completo = true; motivo = p.motivo_textual || ''; derivacion = p.derivacion || ''; }
  }
} catch(e) {}
const datos = { ...($('Merge State').first().json.datos_recolectados || {}), ...(completo ? { motivo_textual: motivo, derivacion } : {}) };
return { json: {
  telefono: $('Merge State').first().json.telefono,
  text: $('Merge State').first().json.text,
  paso_actual: $('Merge State').first().json.paso_actual,
  datos_recolectados: $('Merge State').first().json.datos_recolectados,
  c1_completo: completo,
  datos_update: JSON.stringify(datos),
  output: completo ? '¡Gracias! Un momento...' : resp
}};
'@

$CODE_EXTRACT_FECHA = @'
const rawValor = ($json.valor || '').trim();
const match = rawValor.match(/\d{4}-\d{2}-\d{2}/);
const fecha = match ? match[0] : null;
let valido = false;
let output = 'No pude interpretar la fecha. ¿Podés escribirla como DD/MM/AAAA?';
if (fecha) {
  const d = new Date(fecha + 'T12:00:00-03:00');
  const dia = d.getDay();
  valido = d > new Date() && dia >= 1 && dia <= 5;
  if (!valido) output = 'Esa fecha no tiene atención. El Dr. atiende lunes a viernes. ¿Qué otro día preferís?';
}
return { json: {
  telefono: $('Merge State').first().json.telefono,
  text: $('Merge State').first().json.text,
  paso_actual: $('Merge State').first().json.paso_actual,
  datos_recolectados: $('Merge State').first().json.datos_recolectados,
  fecha_parsed: fecha,
  valid: valido,
  output
}};
'@

$CODE_C2_HORARIO = @'
const t = ($json.text || '').trim();
const valido = /^\d{1,2}:\d{2}$/.test(t);
return { json: {
  telefono: $json.telefono,
  text: $json.text,
  paso_actual: $json.paso_actual,
  camino: $json.camino,
  datos_recolectados: $json.datos_recolectados,
  valid: valido,
  horario_text: valido ? t : null,
  output: valido ? '¡Perfecto! Registrando tu turno...' : 'No reconocí ese horario. Escribí en formato HH:MM (ejemplo: 10:00).'
}};
'@

$CODE_C3_FOTO = @'
const t = ($json.text || '').trim() || 'foto_recibida';
const datos = { ...($json.datos_recolectados || {}), foto_cajas: t };
return { json: {
  telefono: $json.telefono,
  text: $json.text,
  paso_actual: $json.paso_actual,
  camino: $json.camino,
  datos_recolectados: $json.datos_recolectados,
  datos_update: JSON.stringify(datos),
  output: '¿Tenés alguna orden médica de tu obra social para adjuntar? Es necesaria. Si no tenés, escribí "no".'
}};
'@

$CODE_PARSE_C3 = @'
const resp = ($json.output || '').trim();
let completo = false, descripcion = '';
try {
  const m = resp.match(/\{[\s\S]*\}/);
  if (m) {
    const p = JSON.parse(m[0]);
    if (p.completo === true) { completo = true; descripcion = p.descripcion || ''; }
  }
} catch(e) {}
const datos = { ...($('Merge State').first().json.datos_recolectados || {}), ...(completo ? { descripcion } : {}) };
return { json: {
  telefono: $('Merge State').first().json.telefono,
  text: $('Merge State').first().json.text,
  paso_actual: $('Merge State').first().json.paso_actual,
  datos_recolectados: $('Merge State').first().json.datos_recolectados,
  c3_completo: completo,
  datos_update: JSON.stringify(datos),
  output: completo ? '¡Gracias! Un momento...' : resp
}};
'@

$PROMPT_C1 = @'
Sos un asistente administrativo del consultorio del Dr. Laplagne, hematólogo.
Tu ÚNICA función es recolectar el motivo de derivación.

REGLAS CRÍTICAS - NUNCA LAS VIOLES:
- NO sos médico. NO evaluás urgencia ni gravedad de síntomas.
- NO hacés preguntas clínicas. NO sugerís diagnósticos ni categorías médicas.
- NO opinás sobre el estado del paciente. NO recomendás tratamientos ni estudios.
- Recolectás la información TAL COMO la proporciona el paciente, sin interpretarla.
- Todas las decisiones clínicas las toma el Dr. Laplagne.

DATOS YA RECOLECTADOS:
={{ JSON.stringify($json.datos_recolectados) }}

OBJETIVO: Recolectar exactamente dos datos:
1. Motivo declarado por el paciente (con sus propias palabras)
2. Quién o qué lo derivó (médico, institución, propia iniciativa, etc.)

Si ya tenés AMBOS datos, respondé EXACTAMENTE con este JSON (nada más):
{"completo": true, "motivo_textual": "...", "derivacion": "..."}

Si falta alguno, hacé UNA sola pregunta administrativa simple para obtenerlo.
'@

$PROMPT_C3 = @'
Sos un asistente administrativo del consultorio del Dr. Laplagne, hematólogo.
Tu ÚNICA función es recolectar una descripción breve de la consulta médica.

REGLAS CRÍTICAS - NUNCA LAS VIOLES:
- NO sos médico. NO evaluás urgencia ni gravedad de síntomas.
- NO hacés preguntas clínicas. NO sugerís diagnósticos ni categorías médicas.
- NO opinás sobre el estado del paciente. NO recomendás tratamientos ni estudios.
- Recolectás la información TAL COMO la proporciona el paciente, sin interpretarla.
- Todas las decisiones clínicas las toma el Dr. Laplagne.

DATOS YA RECOLECTADOS:
={{ JSON.stringify($json.datos_recolectados) }}

OBJETIVO: Recolectar una descripción breve de la consulta médica del paciente.

Cuando el paciente haya dado una descripción suficiente (mínimo una oración), respondé EXACTAMENTE con este JSON (nada más):
{"completo": true, "descripcion": "..."}

Si no ha dado ninguna descripción, pedile que la describa brevemente con UNA pregunta simple.
'@

$PROMPT_ROUTER = @'
Sos un clasificador de intenciones para un bot de turnos de un consultorio médico hematológico.
Tu ÚNICA tarea es identificar la intención del paciente y extraer el valor relevante.
NO respondés al paciente. NO das información. Solo clasificás.

CONTEXTO QUE RECIBÍS:
- Mensaje actual del paciente
- paso_actual: en qué paso del flujo está la conversación
- datos_recolectados: información ya capturada
- fecha_actual: hoy (para calcular fechas relativas)

PASOS POSIBLES DEL FLUJO:
- esperando_opcion: el paciente debe elegir 1, 2 o 3 (menú principal)
- c1/c2/c3_pidiendo_nombre: se espera el nombre completo
- c1/c2/c3_pidiendo_dni: se espera el DNI
- c1/c2_pidiendo_obra_social: se espera nombre de obra social
- c2_eligiendo_tipo: tipo de turno (1=solo consultorio, 2=con laboratorio)
- c2_pidiendo_fecha: fecha del turno
- c2_eligiendo_horario: horario del turno
- c1_recolectando_motivo: motivo de derivación en texto libre
- c3_eligiendo_tipo: tipo de consulta (1=receta, 2=consulta médica)
- c3_recolectando_descripcion: descripción breve de la consulta

INTENCIONES POSIBLES (usá EXACTAMENTE estos nombres):
- elegir_opcion_menu: el paciente elige una opción del menú principal (1, 2 o 3)
- proveer_nombre: el paciente da su nombre completo
- proveer_dni: el paciente da su DNI
- proveer_obra_social: el paciente da su obra social
- elegir_tipo_turno: el paciente elige tipo de turno (1 o 2) en c2_eligiendo_tipo
- elegir_tipo_consulta: el paciente elige tipo de consulta (1 o 2) en c3_eligiendo_tipo
- indicar_fecha: el paciente menciona una fecha para el turno
- indicar_horario: el paciente menciona un horario
- describir_motivo: el paciente describe en texto libre su motivo o consulta
- consultar_otra_cosa: el paciente hace una pregunta fuera del flujo o cambia de tema
- no_clara: no se puede determinar la intención con suficiente claridad

REGLAS DE EXTRACCIÓN DE VALORES:

1. elegir_opcion_menu → valor: '1', '2' o '3'
   'control', 'turno de control', 'seguimiento' → '2'
   'primera vez', 'me derivaron', 'soy nuevo', 'derivación' → '1'
   'receta', 'consulta', 'renovar', 'medicamento' → '3'
   '1', '2', '3' directamente → ese número

2. proveer_nombre → valor: el nombre limpio
   'soy Juan Pérez' → 'Juan Pérez'
   'me llamo Ana' → 'Ana'

3. proveer_dni → valor: solo los dígitos sin puntos ni espacios
   'DNI 42.107.286' → '42107286'
   'mi número es 42107286' → '42107286'

4. proveer_obra_social → valor: nombre de la obra social
   'tengo OSDE' → 'OSDE'
   'no tengo', 'particular', 'ninguna' → 'particular'

5. indicar_fecha → valor: formato YYYY-MM-DD
   Usá fecha_actual para calcular fechas relativas. Nunca devolver fecha pasada.
   'el martes' → próximo martes
   'mañana' → fecha_actual + 1 día
   'el 15' → próximo día 15 del mes

6. indicar_horario → valor: formato HH:MM
   '10am', '10 de la mañana', '10 hs' → '10:00'
   'cuatro de la tarde' → '16:00'

7. describir_motivo → valor: el texto literal del paciente

8. elegir_tipo_turno / elegir_tipo_consulta → valor: '1' o '2'

CONFIANZA:
- alta: muy seguro de la interpretación
- media: hay algo de ambigüedad pero es razonable
- baja: no estás seguro

FORMATO DE RESPUESTA (JSON puro, sin texto adicional, sin markdown):
{"intencion": "nombre_exacto", "valor": "valor_extraido_o_null", "confianza": "alta|media|baja"}

REGLAS CRÍTICAS:
- Respondé SOLO con el JSON. Sin texto antes ni después.
- NUNCA inventes valores no mencionados por el paciente.
- Usá paso_actual para desambiguar cuando sea necesario.
- Si el mensaje no encaja con ninguna intención, usá no_clara.
'@

$CODE_PARSE_INTENT = @'
const respuesta = ($json.output || '').trim();
const INTENCIONES_VALIDAS = [
  'elegir_opcion_menu','proveer_nombre','proveer_dni','proveer_obra_social',
  'elegir_tipo_turno','elegir_tipo_consulta','indicar_fecha','indicar_horario',
  'describir_motivo','consultar_otra_cosa','no_clara'
];
const fallback = { intencion: 'no_clara', valor: null, confianza: 'baja' };

let parsed;
try {
  const limpio = respuesta.replace(/^```json\s*|\s*```$/g, '').trim();
  parsed = JSON.parse(limpio);
  if (!parsed.intencion || !INTENCIONES_VALIDAS.includes(parsed.intencion)) {
    parsed = fallback;
  }
  // Confianza baja → forzar no_clara para que el Switch lo maneje
  if (parsed.confianza === 'baja') {
    parsed.intencion = 'no_clara';
  }
} catch(e) {
  parsed = fallback;
}

const ctx = $('Merge State').first().json;
return { json: {
  telefono: ctx.telefono,
  text: ctx.text,
  paso_actual: ctx.paso_actual,
  camino: ctx.camino,
  datos_recolectados: ctx.datos_recolectados,
  intencion: parsed.intencion,
  valor: parsed.valor,
  confianza: parsed.confianza
}};
'@

# ---------------------------------------------------------------
# BUILD NODES
# ---------------------------------------------------------------

function pgNode($id, $name, $sql, $qr, $pos) {
  $params = [ordered]@{ query = $sql; operation = 'executeQuery'; options = [ordered]@{} }
  if ($qr) { $params.options = [ordered]@{ queryReplacement = $qr } }
  [PSCustomObject][ordered]@{
    id = $id; name = $name
    type = 'n8n-nodes-base.postgres'; typeVersion = 2.6
    position = $pos; parameters = $params
    credentials = $PG_CRED
  }
}

function ifNode($id, $name, $left, $op, $right, $pos) {
  [PSCustomObject][ordered]@{
    id = $id; name = $name
    type = 'n8n-nodes-base.if'; typeVersion = 2.3
    position = $pos
    parameters = [ordered]@{
      conditions = [ordered]@{
        options = [ordered]@{ caseSensitive = $true; leftValue = ''; typeValidation = 'strict'; version = 3 }
        conditions = @([ordered]@{
          id = "cond-$id"
          leftValue = $left; rightValue = $right
          operator = [ordered]@{ type = 'boolean'; operation = $op; name = "filter.operator.$op"; singleValue = $true }
        })
        combinator = 'and'
      }
      options = [ordered]@{}
    }
  }
}

$nodes = @(

# ---- INFRASTRUCTURE ----
[PSCustomObject][ordered]@{
  id = 'a0000001-0000-4000-8000-000000000001'; name = 'Chat Trigger'
  type = '@n8n/n8n-nodes-langchain.chatTrigger'; typeVersion = 1.4
  position = @(0, 0)
  parameters = [ordered]@{ options = [ordered]@{ responseMode = 'lastNode' } }
  webhookId = 'c1a2b3d4-e5f6-4000-8000-a1b2c3d4e5f6'
},

[PSCustomObject][ordered]@{
  id = 'a0000002-0000-4000-8000-000000000002'; name = 'Normalize'
  type = 'n8n-nodes-base.set'; typeVersion = 3.4; position = @(220, 0)
  parameters = [ordered]@{
    assignments = [ordered]@{ assignments = @(
      [ordered]@{ id = 'n1'; name = 'telefono'; value = '={{ $json.sessionId }}'; type = 'string' },
      [ordered]@{ id = 'n2'; name = 'text'; value = '={{ $json.chatInput }}'; type = 'string' }
    )}
    options = [ordered]@{}
  }
},

(pgNode 'a0000003-0000-4000-8000-000000000003' 'Debounce Write' $SQL_DEBOUNCE '={{ $json.telefono }}' @(440, 0)),

[PSCustomObject][ordered]@{
  id = 'a0000004-0000-4000-8000-000000000004'; name = 'Wait 3s'
  type = 'n8n-nodes-base.wait'; typeVersion = 1.1; position = @(660, 0)
  parameters = [ordered]@{ amount = 3; unit = 'seconds'; resume = 'timeInterval' }
  webhookId = 'd4e5f6a1-b2c3-4000-8000-d4e5f6a1b2c3'
},

(pgNode 'a0000005-0000-4000-8000-000000000005' 'Read Estado' $SQL_READ_ESTADO '={{ $("Normalize").first().json.telefono }}' @(880, 0)),

[PSCustomObject][ordered]@{
  id = 'a0000006-0000-4000-8000-000000000006'; name = 'IF Debounce'
  type = 'n8n-nodes-base.if'; typeVersion = 2.3; position = @(1100, 0)
  parameters = [ordered]@{
    conditions = [ordered]@{
      options = [ordered]@{ caseSensitive = $true; leftValue = ''; typeValidation = 'strict'; version = 3 }
      conditions = @([ordered]@{
        id = 'deb-cond'
        leftValue = '={{ $("Debounce Write").first().json.debounce_id }}'
        rightValue = '={{ $json.debounce_id }}'
        operator = [ordered]@{ type = 'string'; operation = 'equals'; name = 'filter.operator.equals' }
      })
      combinator = 'and'
    }
    options = [ordered]@{}
  }
},

[PSCustomObject][ordered]@{
  id = 'a0000007-0000-4000-8000-000000000007'; name = 'Merge State'
  type = 'n8n-nodes-base.set'; typeVersion = 3.4; position = @(1320, 0)
  parameters = [ordered]@{
    assignments = [ordered]@{ assignments = @(
      [ordered]@{ id = 'm1'; name = 'telefono'; value = '={{ $("Normalize").first().json.telefono }}'; type = 'string' },
      [ordered]@{ id = 'm2'; name = 'text'; value = '={{ $("Normalize").first().json.text }}'; type = 'string' },
      [ordered]@{ id = 'm3'; name = 'paso_actual'; value = '={{ $json.paso_actual || """" }}'; type = 'string' },
      [ordered]@{ id = 'm4'; name = 'camino'; value = '={{ $json.camino ?? 0 }}'; type = 'number' },
      [ordered]@{ id = 'm5'; name = 'datos_recolectados'; value = '={{ $json.datos_recolectados ?? {} }}'; type = 'object' }
    )}
    options = [ordered]@{}
  }
},

[PSCustomObject][ordered]@{
  id = 'a0000008-0000-4000-8000-000000000008'; name = 'Switch Router'
  type = 'n8n-nodes-base.switch'; typeVersion = 3.4; position = @(1540, 0)
  parameters = [ordered]@{
    rules = [ordered]@{ values = @(
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r0'; leftValue='={{ $json.paso_actual }}'; rightValue=''; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='INICIO' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r1'; leftValue='={{ $json.paso_actual }}'; rightValue='esperando_opcion'; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='MENU' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r2'; leftValue='={{ $json.paso_actual }}'; rightValue='pidiendo_nombre'; operator=[ordered]@{ type='string'; operation='contains'; name='filter.operator.contains'} }); combinator='and' }; renameOutput=$true; outputKey='collect_nombre' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r3'; leftValue='={{ $json.paso_actual }}'; rightValue='pidiendo_dni'; operator=[ordered]@{ type='string'; operation='contains'; name='filter.operator.contains'} }); combinator='and' }; renameOutput=$true; outputKey='collect_dni' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r4'; leftValue='={{ $json.paso_actual }}'; rightValue='pidiendo_obra_social'; operator=[ordered]@{ type='string'; operation='contains'; name='filter.operator.contains'} }); combinator='and' }; renameOutput=$true; outputKey='collect_obra' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r5'; leftValue='={{ $json.paso_actual }}'; rightValue='eligiendo_tipo'; operator=[ordered]@{ type='string'; operation='contains'; name='filter.operator.contains'} }); combinator='and' }; renameOutput=$true; outputKey='choose_tipo' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r6'; leftValue='={{ $json.paso_actual }}'; rightValue='c1_recolectando_motivo'; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='c1_motivo' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r7'; leftValue='={{ $json.paso_actual }}'; rightValue='c1_esperando_estudios'; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='c1_estudios' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r8'; leftValue='={{ $json.paso_actual }}'; rightValue='c2_pidiendo_fecha'; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='c2_fecha' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r9'; leftValue='={{ $json.paso_actual }}'; rightValue='c2_eligiendo_horario'; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='c2_horario' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r10'; leftValue='={{ $json.paso_actual }}'; rightValue='c3_esperando_foto_cajas'; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='c3_foto' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r11'; leftValue='={{ $json.paso_actual }}'; rightValue='c3_recolectando_descripcion'; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='c3_desc' },
      [ordered]@{ conditions = [ordered]@{ options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }; conditions = @([ordered]@{ id='r12'; leftValue='={{ $json.paso_actual }}'; rightValue='c3_esperando_orden'; operator=[ordered]@{ type='string'; operation='equals'; name='filter.operator.equals'} }); combinator='and' }; renameOutput=$true; outputKey='c3_orden' }
    )}
    options = [ordered]@{ fallbackOutput = 'extra'; renameFallbackOutput = 'other' }
  }
},

# ---- INICIO ----
(pgNode 'a0000009-0000-4000-8000-000000000009' 'INICIO' $SQL_INICIO '={{ $json.telefono }}' @(1800, -1600)),

# ---- MENU ----
[PSCustomObject][ordered]@{
  id = 'a0000010-0000-4000-8000-000000000010'; name = 'Code Validate Menu'
  type = 'n8n-nodes-base.code'; typeVersion = 2; position = @(1800, -1200)
  parameters = [ordered]@{ jsCode = $CODE_MENU; mode = 'runOnceForEachItem'; language = 'javaScript' }
},

[PSCustomObject][ordered]@{
  id = 'a0000011-0000-4000-8000-000000000011'; name = 'IF Menu Valid'
  type = 'n8n-nodes-base.if'; typeVersion = 2.3; position = @(2020, -1200)
  parameters = [ordered]@{
    conditions = [ordered]@{
      options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }
      conditions = @([ordered]@{ id='mv'; leftValue='={{ $json.valid }}'; rightValue=''; operator=[ordered]@{ type='boolean'; operation='true'; name='filter.operator.true'; singleValue=$true } })
      combinator = 'and'
    }
    options = [ordered]@{}
  }
},

(pgNode 'a0000012-0000-4000-8000-000000000012' 'Postgres Menu' $SQL_MENU_UPDATE '={{ $json.telefono }},={{ $json.next_paso }},={{ $json.next_camino }}' @(2240, -1200)),

# ---- SHARED COLLECT TEXT ----
[PSCustomObject][ordered]@{
  id = 'a0000013-0000-4000-8000-000000000013'; name = 'Code Collect Text'
  type = 'n8n-nodes-base.code'; typeVersion = 2; position = @(1800, -800)
  parameters = [ordered]@{ jsCode = $CODE_COLLECT; mode = 'runOnceForEachItem'; language = 'javaScript' }
},

[PSCustomObject][ordered]@{
  id = 'a0000014-0000-4000-8000-000000000014'; name = 'IF Collect Valid'
  type = 'n8n-nodes-base.if'; typeVersion = 2.3; position = @(2020, -800)
  parameters = [ordered]@{
    conditions = [ordered]@{
      options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }
      conditions = @([ordered]@{ id='cv'; leftValue='={{ $json.valid }}'; rightValue=''; operator=[ordered]@{ type='boolean'; operation='true'; name='filter.operator.true'; singleValue=$true } })
      combinator = 'and'
    }
    options = [ordered]@{}
  }
},

(pgNode 'a0000015-0000-4000-8000-000000000015' 'Postgres Collect' $SQL_COLLECT_UPDATE '={{ $json.telefono }},={{ $json.next_paso }},={{ $json.datos_update }}' @(2240, -800)),

# ---- SHARED CHOOSE TYPE ----
[PSCustomObject][ordered]@{
  id = 'a0000016-0000-4000-8000-000000000016'; name = 'Code Choose Type'
  type = 'n8n-nodes-base.code'; typeVersion = 2; position = @(1800, -400)
  parameters = [ordered]@{ jsCode = $CODE_CHOOSE_TYPE; mode = 'runOnceForEachItem'; language = 'javaScript' }
},

[PSCustomObject][ordered]@{
  id = 'a0000017-0000-4000-8000-000000000017'; name = 'IF Type Valid'
  type = 'n8n-nodes-base.if'; typeVersion = 2.3; position = @(2020, -400)
  parameters = [ordered]@{
    conditions = [ordered]@{
      options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }
      conditions = @([ordered]@{ id='tv'; leftValue='={{ $json.valid }}'; rightValue=''; operator=[ordered]@{ type='boolean'; operation='true'; name='filter.operator.true'; singleValue=$true } })
      combinator = 'and'
    }
    options = [ordered]@{}
  }
},

(pgNode 'a0000018-0000-4000-8000-000000000018' 'Postgres Type' $SQL_TYPE_UPDATE '={{ $json.telefono }},={{ $json.next_paso }},={{ $json.datos_update }}' @(2240, -400)),

# ---- C1: recolectando_motivo ----
[PSCustomObject][ordered]@{
  id = 'a0000019-0000-4000-8000-000000000019'; name = 'AI Agent C1'
  type = '@n8n/n8n-nodes-langchain.agent'; typeVersion = 3.1; position = @(1800, 0)
  parameters = [ordered]@{
    promptType = 'define'
    text = '={{ $json.text }}'
    options = [ordered]@{
      systemMessage = "=$($PROMPT_C1)"
      maxIterations = 3
      returnIntermediateSteps = $false
    }
  }
},

[PSCustomObject][ordered]@{
  id = 'a0000020-0000-4000-8000-000000000020'; name = 'OpenAI C1'
  type = '@n8n/n8n-nodes-langchain.lmChatOpenAi'; typeVersion = 1.3; position = @(1800, 220)
  parameters = [ordered]@{
    model = [ordered]@{ __rl=$true; mode='list'; value='gpt-4o-mini'; cachedResultName='gpt-4o-mini' }
    options = [ordered]@{ maxTokens = 400; temperature = 0.2 }
  }
  credentials = $OAI_CRED
},

[PSCustomObject][ordered]@{
  id = 'a0000021-0000-4000-8000-000000000021'; name = 'Code Parse C1'
  type = 'n8n-nodes-base.code'; typeVersion = 2; position = @(2020, 0)
  parameters = [ordered]@{ jsCode = $CODE_PARSE_C1; mode = 'runOnceForEachItem'; language = 'javaScript' }
},

[PSCustomObject][ordered]@{
  id = 'a0000022-0000-4000-8000-000000000022'; name = 'IF C1 Complete'
  type = 'n8n-nodes-base.if'; typeVersion = 2.3; position = @(2240, 0)
  parameters = [ordered]@{
    conditions = [ordered]@{
      options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }
      conditions = @([ordered]@{ id='c1c'; leftValue='={{ $json.c1_completo }}'; rightValue=''; operator=[ordered]@{ type='boolean'; operation='true'; name='filter.operator.true'; singleValue=$true } })
      combinator = 'and'
    }
    options = [ordered]@{}
  }
},

(pgNode 'a0000023-0000-4000-8000-000000000023' 'Postgres C1 Update' $SQL_C1_UPDATE '={{ $json.telefono }},={{ $json.datos_update }}' @(2460, 0)),

# ---- C1: esperando_estudios → FINAL ----
(pgNode 'a0000024-0000-4000-8000-000000000024' 'Postgres C1 FINAL' $SQL_C1_FINAL '={{ $json.telefono }},={{ $json.datos_recolectados.nombre }},={{ $json.datos_recolectados.dni }},={{ $json.datos_recolectados.obra_social }},={{ ($json.datos_recolectados.motivo_textual || "") + " | Derivacion: " + ($json.datos_recolectados.derivacion || "") + " | Estudios: " + $json.text }}' @(1800, 400)),

# ---- C2: pidiendo_fecha ----
[PSCustomObject][ordered]@{
  id = 'a0000025-0000-4000-8000-000000000025'; name = 'HTTP Date Parse'
  type = 'n8n-nodes-base.httpRequest'; typeVersion = 4.2; position = @(1800, 800)
  parameters = [ordered]@{
    method = 'POST'
    url = 'https://api.openai.com/v1/chat/completions'
    authentication = 'predefinedCredentialType'
    nodeCredentialType = 'openAiApi'
    sendBody = $true
    specifyBody = 'json'
    jsonBody = '={{ JSON.stringify({ model: "gpt-4o-mini", max_tokens: 20, temperature: 0, messages: [{ role: "user", content: "Convertí al formato YYYY-MM-DD. Solo la fecha, nada más. Hoy: " + new Date().toLocaleDateString("en-CA") + ". Fecha a convertir: " + $json.text }] }) }}'
    options = [ordered]@{}
  }
  credentials = $OAI_CRED
},

[PSCustomObject][ordered]@{
  id = 'a0000026-0000-4000-8000-000000000026'; name = 'Code Extract Fecha'
  type = 'n8n-nodes-base.code'; typeVersion = 2; position = @(2020, 800)
  parameters = [ordered]@{ jsCode = $CODE_EXTRACT_FECHA; mode = 'runOnceForEachItem'; language = 'javaScript' }
},

[PSCustomObject][ordered]@{
  id = 'a0000027-0000-4000-8000-000000000027'; name = 'IF Fecha Valid'
  type = 'n8n-nodes-base.if'; typeVersion = 2.3; position = @(2240, 800)
  parameters = [ordered]@{
    conditions = [ordered]@{
      options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }
      conditions = @([ordered]@{ id='fv'; leftValue='={{ $json.valid }}'; rightValue=''; operator=[ordered]@{ type='boolean'; operation='true'; name='filter.operator.true'; singleValue=$true } })
      combinator = 'and'
    }
    options = [ordered]@{}
  }
},

(pgNode 'a0000028-0000-4000-8000-000000000028' 'Postgres C2 Horarios' $SQL_C2_HORARIOS '={{ $json.telefono }},={{ $json.fecha_parsed }}' @(2460, 800)),

# ---- C2: eligiendo_horario ----
[PSCustomObject][ordered]@{
  id = 'a0000029-0000-4000-8000-000000000029'; name = 'Code C2 Horario'
  type = 'n8n-nodes-base.code'; typeVersion = 2; position = @(1800, 1200)
  parameters = [ordered]@{ jsCode = $CODE_C2_HORARIO; mode = 'runOnceForEachItem'; language = 'javaScript' }
},

[PSCustomObject][ordered]@{
  id = 'a0000030-0000-4000-8000-000000000030'; name = 'IF Horario Valid'
  type = 'n8n-nodes-base.if'; typeVersion = 2.3; position = @(2020, 1200)
  parameters = [ordered]@{
    conditions = [ordered]@{
      options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }
      conditions = @([ordered]@{ id='hv'; leftValue='={{ $json.valid }}'; rightValue=''; operator=[ordered]@{ type='boolean'; operation='true'; name='filter.operator.true'; singleValue=$true } })
      combinator = 'and'
    }
    options = [ordered]@{}
  }
},

(pgNode 'a0000031-0000-4000-8000-000000000031' 'Postgres C2 FINAL' $SQL_C2_FINAL '={{ $json.telefono }},={{ $json.datos_recolectados.nombre }},={{ $json.datos_recolectados.dni }},={{ $json.datos_recolectados.obra_social }},={{ $json.datos_recolectados.fecha_preferida }},={{ $json.horario_text }},={{ $json.datos_recolectados.tipo_elegido }}' @(2240, 1200)),

# ---- C3: esperando_foto_cajas ----
[PSCustomObject][ordered]@{
  id = 'a0000032-0000-4000-8000-000000000032'; name = 'Code C3 Foto'
  type = 'n8n-nodes-base.code'; typeVersion = 2; position = @(1800, 1600)
  parameters = [ordered]@{ jsCode = $CODE_C3_FOTO; mode = 'runOnceForEachItem'; language = 'javaScript' }
},

(pgNode 'a0000033-0000-4000-8000-000000000033' 'Postgres C3 Foto' $SQL_C3_FOTO '={{ $json.telefono }},={{ $json.datos_update }}' @(2020, 1600)),

# ---- C3: recolectando_descripcion ----
[PSCustomObject][ordered]@{
  id = 'a0000034-0000-4000-8000-000000000034'; name = 'AI Agent C3'
  type = '@n8n/n8n-nodes-langchain.agent'; typeVersion = 3.1; position = @(1800, 2000)
  parameters = [ordered]@{
    promptType = 'define'
    text = '={{ $json.text }}'
    options = [ordered]@{
      systemMessage = "=$($PROMPT_C3)"
      maxIterations = 3
      returnIntermediateSteps = $false
    }
  }
},

[PSCustomObject][ordered]@{
  id = 'a0000035-0000-4000-8000-000000000035'; name = 'OpenAI C3'
  type = '@n8n/n8n-nodes-langchain.lmChatOpenAi'; typeVersion = 1.3; position = @(1800, 2220)
  parameters = [ordered]@{
    model = [ordered]@{ __rl=$true; mode='list'; value='gpt-4o-mini'; cachedResultName='gpt-4o-mini' }
    options = [ordered]@{ maxTokens = 300; temperature = 0.2 }
  }
  credentials = $OAI_CRED
},

[PSCustomObject][ordered]@{
  id = 'a0000036-0000-4000-8000-000000000036'; name = 'Code Parse C3'
  type = 'n8n-nodes-base.code'; typeVersion = 2; position = @(2020, 2000)
  parameters = [ordered]@{ jsCode = $CODE_PARSE_C3; mode = 'runOnceForEachItem'; language = 'javaScript' }
},

[PSCustomObject][ordered]@{
  id = 'a0000037-0000-4000-8000-000000000037'; name = 'IF C3 Complete'
  type = 'n8n-nodes-base.if'; typeVersion = 2.3; position = @(2240, 2000)
  parameters = [ordered]@{
    conditions = [ordered]@{
      options = [ordered]@{ caseSensitive=$true; leftValue=''; typeValidation='strict'; version=3 }
      conditions = @([ordered]@{ id='c3c'; leftValue='={{ $json.c3_completo }}'; rightValue=''; operator=[ordered]@{ type='boolean'; operation='true'; name='filter.operator.true'; singleValue=$true } })
      combinator = 'and'
    }
    options = [ordered]@{}
  }
},

(pgNode 'a0000038-0000-4000-8000-000000000038' 'Postgres C3 Desc' $SQL_C3_DESC '={{ $json.telefono }},={{ $json.datos_update }}' @(2460, 2000)),

# ---- C3: esperando_orden → FINAL ----
(pgNode 'a0000039-0000-4000-8000-000000000039' 'Postgres C3 FINAL' $SQL_C3_FINAL '={{ $json.telefono }},={{ $json.datos_recolectados.nombre }},={{ $json.datos_recolectados.dni }},={{ $json.datos_recolectados.tipo_elegido }},={{ $json.datos_recolectados.tipo_elegido }},={{ $json.datos_recolectados.descripcion || $json.text }}' @(1800, 2400)),

# ---- EXCEPCIONES ----
[PSCustomObject][ordered]@{
  id = 'a0000040-0000-4000-8000-000000000040'; name = 'Set Excepcion'
  type = 'n8n-nodes-base.set'; typeVersion = 3.4; position = @(1800, 2800)
  parameters = [ordered]@{
    assignments = [ordered]@{ assignments = @(
      [ordered]@{ id = 'ex1'; name = 'output'; value = 'No entendí tu mensaje. ¿En qué puedo ayudarte? Escribí 1, 2 o 3 para elegir una opción, o "reiniciar" para empezar de nuevo.'; type = 'string' }
    )}
    options = [ordered]@{}
  }
},

# ---- STICKY NOTES ----
[PSCustomObject][ordered]@{
  id = 'sk000001-0000-4000-8000-000000000001'; name = 'Sticky INFRA'
  type = 'n8n-nodes-base.stickyNote'; typeVersion = 1; position = @(-220, -280)
  parameters = [ordered]@{ content = "## INFRAESTRUCTURA`nChat Trigger → Normalize → Debounce Write (CREATE TABLE + UPSERT debounce_id) → Wait 3s → Read Estado → IF Debounce (match?) → Merge State → Switch Router`n`n**Debounce**: evita doble procesamiento. Si otro mensaje llega en los 3s, sobreescribe debounce_id y el primero se descarta.`n**Merge State**: combina datos del trigger (telefono, text) con el estado de la BD (paso_actual, datos_recolectados)."; height = 260; width = 780; color = 4 }
},
[PSCustomObject][ordered]@{
  id = 'sk000002-0000-4000-8000-000000000002'; name = 'Sticky INICIO'
  type = 'n8n-nodes-base.stickyNote'; typeVersion = 1; position = @(1700, -1720)
  parameters = [ordered]@{ content = "## INICIO`npaso_actual = '' (nuevo usuario o reset)`nReset completo del estado → saludo + menú"; height = 160; width = 320; color = 5 }
},
[PSCustomObject][ordered]@{
  id = 'sk000003-0000-4000-8000-000000000003'; name = 'Sticky MENU'
  type = 'n8n-nodes-base.stickyNote'; typeVersion = 1; position = @(1700, -1320)
  parameters = [ordered]@{ content = "## MENÚ`npaso_actual = 'esperando_opcion'`nValida 1/2/3 → actualiza paso + camino"; height = 160; width = 320; color = 5 }
},
[PSCustomObject][ordered]@{
  id = 'sk000004-0000-4000-8000-000000000004'; name = 'Sticky SHARED'
  type = 'n8n-nodes-base.stickyNote'; typeVersion = 1; position = @(1700, -920)
  parameters = [ordered]@{ content = "## COMPARTIDOS`n**Collect Text** (c1/c2/c3 nombre, dni, obra_social)`n**Choose Type** (c2/c3 eligiendo_tipo)`nConfig-table pattern: 1 nodo maneja 8+ pasos."; height = 260; width = 320; color = 6 }
},
[PSCustomObject][ordered]@{
  id = 'sk000005-0000-4000-8000-000000000005'; name = 'Sticky C1'
  type = 'n8n-nodes-base.stickyNote'; typeVersion = 1; position = @(1700, -120)
  parameters = [ordered]@{ content = '## CAMINO 1 - Primera vez' + "`nc1_recolectando_motivo: AI Agent (gpt-4o-mini) + parse JSON`nc1_esperando_estudios: FINAL (INSERT paciente + solicitud_primera_vez)"; height = 200; width = 320; color = 7 }
},
[PSCustomObject][ordered]@{
  id = 'sk000006-0000-4000-8000-000000000006'; name = 'Sticky C2'
  type = 'n8n-nodes-base.stickyNote'; typeVersion = 1; position = @(1700, 680)
  parameters = [ordered]@{ content = "## CAMINO 2 - Control/Turno`nc2_pidiendo_fecha: OpenAI parse fecha + validar lun-vie + horarios disponibles`nc2_eligiendo_horario: validar formato HH:MM + FINAL (INSERT turno)"; height = 220; width = 320; color = 3 }
},
[PSCustomObject][ordered]@{
  id = 'sk000007-0000-4000-8000-000000000007'; name = 'Sticky C3'
  type = 'n8n-nodes-base.stickyNote'; typeVersion = 1; position = @(1700, 1480)
  parameters = [ordered]@{ content = "## CAMINO 3 - Receta/Consulta`nc3_esperando_foto_cajas: acepta foto o texto + UPDATE`nc3_recolectando_descripcion: AI Agent + parse JSON`nc3_esperando_orden: FINAL (INSERT receta_consulta)"; height = 240; width = 320; color = 3 }
}
)

# ---------------------------------------------------------------
# BUILD CONNECTIONS
# ---------------------------------------------------------------

$connections = [ordered]@{
  'Chat Trigger'    = [ordered]@{ main = @(,@(@{ node='Normalize'; type='main'; index=0 })) }
  'Normalize'       = [ordered]@{ main = @(,@(@{ node='Debounce Write'; type='main'; index=0 })) }
  'Debounce Write'  = [ordered]@{ main = @(,@(@{ node='Wait 3s'; type='main'; index=0 })) }
  'Wait 3s'         = [ordered]@{ main = @(,@(@{ node='Read Estado'; type='main'; index=0 })) }
  'Read Estado'     = [ordered]@{ main = @(,@(@{ node='IF Debounce'; type='main'; index=0 })) }
  'IF Debounce'     = [ordered]@{ main = @(,@(@{ node='Merge State'; type='main'; index=0 })) }
  'Merge State'     = [ordered]@{ main = @(,@(@{ node='Switch Router'; type='main'; index=0 })) }
  'Switch Router'   = [ordered]@{ main = (
    ,@(@{ node='INICIO'; type='main'; index=0 }) +                # 0: INICIO
    ,@(@{ node='Code Validate Menu'; type='main'; index=0 }) +    # 1: MENU
    ,@(@{ node='Code Collect Text'; type='main'; index=0 }) +     # 2: collect_nombre
    ,@(@{ node='Code Collect Text'; type='main'; index=0 }) +     # 3: collect_dni
    ,@(@{ node='Code Collect Text'; type='main'; index=0 }) +     # 4: collect_obra
    ,@(@{ node='Code Choose Type'; type='main'; index=0 }) +      # 5: choose_tipo
    ,@(@{ node='AI Agent C1'; type='main'; index=0 }) +           # 6: c1_motivo
    ,@(@{ node='Postgres C1 FINAL'; type='main'; index=0 }) +     # 7: c1_estudios
    ,@(@{ node='HTTP Date Parse'; type='main'; index=0 }) +       # 8: c2_fecha
    ,@(@{ node='Code C2 Horario'; type='main'; index=0 }) +       # 9: c2_horario
    ,@(@{ node='Code C3 Foto'; type='main'; index=0 }) +          # 10: c3_foto
    ,@(@{ node='AI Agent C3'; type='main'; index=0 }) +           # 11: c3_desc
    ,@(@{ node='Postgres C3 FINAL'; type='main'; index=0 }) +     # 12: c3_orden
    ,@(@{ node='Set Excepcion'; type='main'; index=0 })            # 13: fallback
  )}
  # MENU
  'Code Validate Menu' = [ordered]@{ main = @(,@(@{ node='IF Menu Valid'; type='main'; index=0 })) }
  'IF Menu Valid'      = [ordered]@{ main = @(,@(@{ node='Postgres Menu'; type='main'; index=0 })) }
  # COLLECT
  'Code Collect Text'  = [ordered]@{ main = @(,@(@{ node='IF Collect Valid'; type='main'; index=0 })) }
  'IF Collect Valid'   = [ordered]@{ main = @(,@(@{ node='Postgres Collect'; type='main'; index=0 })) }
  # CHOOSE TYPE
  'Code Choose Type'   = [ordered]@{ main = @(,@(@{ node='IF Type Valid'; type='main'; index=0 })) }
  'IF Type Valid'      = [ordered]@{ main = @(,@(@{ node='Postgres Type'; type='main'; index=0 })) }
  # C1
  'AI Agent C1'        = [ordered]@{ main = @(,@(@{ node='Code Parse C1'; type='main'; index=0 })) }
  'OpenAI C1'          = [ordered]@{ ai_languageModel = @(,@(@{ node='AI Agent C1'; type='ai_languageModel'; index=0 })) }
  'Code Parse C1'      = [ordered]@{ main = @(,@(@{ node='IF C1 Complete'; type='main'; index=0 })) }
  'IF C1 Complete'     = [ordered]@{ main = @(,@(@{ node='Postgres C1 Update'; type='main'; index=0 })) }
  # C2
  'HTTP Date Parse'    = [ordered]@{ main = @(,@(@{ node='Code Extract Fecha'; type='main'; index=0 })) }
  'Code Extract Fecha' = [ordered]@{ main = @(,@(@{ node='IF Fecha Valid'; type='main'; index=0 })) }
  'IF Fecha Valid'     = [ordered]@{ main = @(,@(@{ node='Postgres C2 Horarios'; type='main'; index=0 })) }
  'Code C2 Horario'    = [ordered]@{ main = @(,@(@{ node='IF Horario Valid'; type='main'; index=0 })) }
  'IF Horario Valid'   = [ordered]@{ main = @(,@(@{ node='Postgres C2 FINAL'; type='main'; index=0 })) }
  # C3
  'Code C3 Foto'       = [ordered]@{ main = @(,@(@{ node='Postgres C3 Foto'; type='main'; index=0 })) }
  'AI Agent C3'        = [ordered]@{ main = @(,@(@{ node='Code Parse C3'; type='main'; index=0 })) }
  'OpenAI C3'          = [ordered]@{ ai_languageModel = @(,@(@{ node='AI Agent C3'; type='ai_languageModel'; index=0 })) }
  'Code Parse C3'      = [ordered]@{ main = @(,@(@{ node='IF C3 Complete'; type='main'; index=0 })) }
  'IF C3 Complete'     = [ordered]@{ main = @(,@(@{ node='Postgres C3 Desc'; type='main'; index=0 })) }
}

# ---------------------------------------------------------------
# ASSEMBLE & PUT (actualizar workflow existente)
# ---------------------------------------------------------------

$WORKFLOW_ID = 'u9bJxQdiYluNfBT6'

$workflow = [ordered]@{
  name        = 'Dr. Laplagne - Hibrido'
  nodes       = $nodes
  connections = $connections
  settings    = [ordered]@{ executionOrder = 'v1' }
  staticData  = $null
}

# ---- BACKUP del workflow actual ----
Write-Host "Haciendo backup del workflow actual..."
try {
  $backup     = Invoke-RestMethod -Uri "$apiUrl/api/v1/workflows/$WORKFLOW_ID" -Method GET -Headers $h
  $backupJson = $backup | ConvertTo-Json -Depth 30
  $backupPath = ".\backup_workflow_${WORKFLOW_ID}_$(Get-Date -Format 'yyyyMMdd_HHmmss').json"
  [System.IO.File]::WriteAllText($backupPath, $backupJson, [System.Text.Encoding]::UTF8)
  Write-Host "BACKUP guardado: $backupPath"
} catch {
  Write-Host "ERROR en backup: $_"
  exit 1
}

# ---- PUT ----
$h['Content-Type'] = 'application/json; charset=utf-8'
$json      = $workflow | ConvertTo-Json -Depth 30 -Compress
$bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($json)

try {
  $result = Invoke-RestMethod -Uri "$apiUrl/api/v1/workflows/$WORKFLOW_ID" -Method PUT -Headers $h -Body $bodyBytes
  Write-Host "SUCCESS: workflow actualizado"
  Write-Host "ID:     $($result.id)"
  Write-Host "Name:   $($result.name)"
  Write-Host "Nodes:  $($result.nodes.Count)"
  Write-Host "Active: $($result.active)"
} catch {
  Write-Host "ERROR en PUT: $_"
  Write-Host $_.Exception.Response.StatusCode
  $reader = [System.IO.StreamReader]::new($_.Exception.Response.GetResponseStream())
  Write-Host $reader.ReadToEnd()
}
