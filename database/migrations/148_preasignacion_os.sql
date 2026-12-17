-- ============================================================
-- Migración 148 — Flujo Operaciones antes de SSOMA (reunión con el cliente 14/12/2026, bloque 1)
--   Nuevo orden: OS emitida → Operaciones pre-asigna técnicos y fecha tentativa (paso 1 de M8) → SSOMA valida a ESOS técnicos
--   → envío y aceptación del cliente (1ra conformidad) → Operaciones programa la fecha exacta con los técnicos pre-asignados
--   (paso 2) → el cliente confirma la programación (2da conformidad) → ejecución.
--   1. os_preasignacion .......... pre-asignación de una OS/OM: fecha tentativa (un día), franja horaria opcional.
--      estado: vigente (enviada a SSOMA) · devuelta (SSOMA pidió reasignar; la OS vuelve al paso 1) · reemplazada.
--   2. os_preasignacion_tecnico .. técnicos tentativos (principal y apoyo).
--   3. Las OS/OM ya no entran a SSOMA al emitirse: entran al guardar la pre-asignación (SP_PreAsignarOs).
--   4. Migración de datos (acordada con el front, data de prueba): las OS/OM EMITIDAS que están en SSOMA sin técnicos
--      (pendiente, habilitada, habilitada con excepción o enviada al cliente) regresan al paso 1 de Operaciones: se quita su
--      registro SSOMA y queda el evento devuelta_operaciones en la línea de tiempo. Las aceptadas por el cliente, programadas
--      o en curso no cambian.
--   Sin estados nuevos en orden_servicio: la bandeja de Operaciones los muestra como sub-estados (pendiente_preasignacion,
--   observada_programacion). IDEMPOTENTE.
-- ============================================================

CREATE TABLE IF NOT EXISTS os_preasignacion (
    id_preasignacion   BIGINT        NOT NULL AUTO_INCREMENT,
    id_os              BIGINT        NOT NULL,
    estado             ENUM('vigente','devuelta','reemplazada') NOT NULL DEFAULT 'vigente',
    fecha_tentativa    DATE          NOT NULL,
    hora_inicio        TIME          NULL,
    hora_fin           TIME          NULL,
    observaciones      VARCHAR(500)  NULL,
    motivo_devolucion  VARCHAR(500)  NULL,
    devuelta_por       BIGINT        NULL,
    devuelta_en        DATETIME      NULL,
    -- AUDITORÍA
    creado_en          DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por         BIGINT        NULL,
    modificado_en      DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por     BIGINT        NULL,
    eliminado_en       DATETIME      NULL,
    eliminado_por      BIGINT        NULL,
    PRIMARY KEY (id_preasignacion),
    KEY ix_os_preasignacion_os (id_os, estado)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS os_preasignacion_tecnico (
    id                 BIGINT        NOT NULL AUTO_INCREMENT,
    id_preasignacion   BIGINT        NOT NULL,
    id_usuario         BIGINT        NOT NULL,
    rol                ENUM('principal','apoyo') NOT NULL DEFAULT 'apoyo',
    -- AUDITORÍA
    creado_en          DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por         BIGINT        NULL,
    modificado_en      DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por     BIGINT        NULL,
    eliminado_en       DATETIME      NULL,
    eliminado_por      BIGINT        NULL,
    PRIMARY KEY (id),
    KEY ix_os_preasignacion_tecnico (id_preasignacion)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ── Migración de datos: emitidas en SSOMA sin técnicos → paso 1 de Operaciones ──
INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
SELECT v.id_os, 'devuelta_operaciones', NULL,
       JSON_OBJECT('origen', 'migracion_148', 'estadoAnterior', v.estado_ssoma,
                   'motivo', 'Nuevo flujo: Operaciones pre-asigna los técnicos antes de la validación SSOMA')
FROM   ssoma_validacion_os v
JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado = 'emitida'
WHERE  v.estado_ssoma IN ('pendiente_ssoma', 'habilitada_ssoma', 'habilitada_con_excepcion', 'enviada_cliente')
  AND  NOT EXISTS (SELECT 1 FROM os_preasignacion p WHERE p.id_os = v.id_os AND p.estado = 'vigente' AND p.eliminado_en IS NULL);

DELETE v
FROM   ssoma_validacion_os v
JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado = 'emitida'
WHERE  v.estado_ssoma IN ('pendiente_ssoma', 'habilitada_ssoma', 'habilitada_con_excepcion', 'enviada_cliente')
  AND  NOT EXISTS (SELECT 1 FROM os_preasignacion p WHERE p.id_os = v.id_os AND p.estado = 'vigente' AND p.eliminado_en IS NULL);

-- ── Verificación ─────────────────────────────────────────────────────────────
SELECT 'Migración 148 tablas (debe ser 2)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('os_preasignacion', 'os_preasignacion_tecnico')) AS valor
UNION ALL
SELECT 'Emitidas en SSOMA sin pre-asignación (debe ser 0)',
       (SELECT COUNT(*) FROM ssoma_validacion_os v
        JOIN orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado = 'emitida'
        WHERE v.estado_ssoma IN ('pendiente_ssoma', 'habilitada_ssoma', 'habilitada_con_excepcion', 'enviada_cliente')
          AND NOT EXISTS (SELECT 1 FROM os_preasignacion p WHERE p.id_os = v.id_os AND p.estado = 'vigente' AND p.eliminado_en IS NULL));
