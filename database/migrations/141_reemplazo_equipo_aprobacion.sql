-- ============================================================
-- Migración 141 — Reemplazo de equipo con aprobación de Jefatura (App Mobile)
--   Escanear el QR de un equipo que ocuparía el lugar de otro ya NO lo reemplaza: crea una solicitud que le llega al encargado del área
--   (aparece en Aprobaciones). El reemplazo se aplica recién cuando la aprueba. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS reemplazo_equipo_os (
    id_solicitud       BIGINT       NOT NULL AUTO_INCREMENT,
    id_os              BIGINT       NOT NULL,
    id_os_equipo       BIGINT       NOT NULL,                   -- objetivo (os_equipo) cuyo equipo se cambiaría
    id_equipo_anterior BIGINT       NOT NULL,
    id_equipo_nuevo    BIGINT       NOT NULL,                   -- equipo escaneado por el técnico
    id_tecnico         BIGINT       NOT NULL,
    estado             ENUM('pendiente','aprobada','rechazada') NOT NULL DEFAULT 'pendiente',
    area_destino       VARCHAR(30)  NULL,                       -- AREA_USUARIO del encargado al que se avisó (según la RQ)
    solicitado_en      DATETIME     NULL,
    id_jefe            BIGINT       NULL,
    resuelto_en        DATETIME     NULL,
    comentario         VARCHAR(500) NULL,
    -- AUDITORÍA
    creado_en          DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por         BIGINT       NULL,
    modificado_en      DATETIME     NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por     BIGINT       NULL,
    eliminado_en       DATETIME     NULL,
    eliminado_por      BIGINT       NULL,
    PRIMARY KEY (id_solicitud),
    KEY ix_reemplazo_equipo_os (id_os, estado),
    KEY ix_reemplazo_equipo_estado (estado, solicitado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

SELECT 'Migración 141 (debe ser 1)' AS verificacion, COUNT(*) AS valor FROM information_schema.TABLES
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'reemplazo_equipo_os';
