-- ============================================================
-- Migración 156 — Cierre de una OS / OM con objetivos sin terminar, con aprobación de Jefatura (App Mobile)
--   El técnico pide cerrar la orden por completo; le llega al encargado del área (Aprobaciones) y la orden se finaliza recién cuando la aprueba. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS cierre_os_solicitud (
    id_solicitud       BIGINT       NOT NULL AUTO_INCREMENT,
    id_os              BIGINT       NOT NULL,
    id_tecnico         BIGINT       NOT NULL,
    motivo             VARCHAR(500) NOT NULL,
    objetivos          INT          NOT NULL DEFAULT 0,          -- al momento de pedirlo
    sin_terminar       INT          NOT NULL DEFAULT 0,
    firmados           INT          NOT NULL DEFAULT 0,
    estado             ENUM('pendiente','aprobada','rechazada') NOT NULL DEFAULT 'pendiente',
    area_destino       VARCHAR(30)  NULL,                        -- AREA_USUARIO del encargado al que se avisó (según la RQ)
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
    KEY ix_cierre_os_solicitud (id_os, estado),
    KEY ix_cierre_os_estado (estado, solicitado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

SELECT 'Migración 156 (debe ser 1)' AS verificacion, COUNT(*) AS valor FROM information_schema.TABLES
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'cierre_os_solicitud';
