-- ============================================================
-- Migración 161 — Reprogramación de los objetivos pendientes de una visita, en la MISMA OS / OM (App Mobile)
--   Al cerrar la jornada el técnico propone una nueva fecha para los objetivos que quedaron sin concluir; Jefatura la aprueba (Aprobaciones) y esos
--   objetivos salen de la visita de hoy (conservan todo lo avanzado) para que Programación agende la nueva visita de la misma orden. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS reprogramacion_os_solicitud (
    id_solicitud       BIGINT       NOT NULL AUTO_INCREMENT,
    id_os              BIGINT       NOT NULL,
    id_programacion    BIGINT       NOT NULL,                        -- la visita de la que salen los objetivos pendientes
    id_tecnico         BIGINT       NOT NULL,
    fecha_propuesta    DATE         NOT NULL,
    hora_inicio        TIME         NOT NULL,
    hora_fin           TIME         NOT NULL,
    motivo             VARCHAR(500) NOT NULL,
    objetivos          INT          NOT NULL DEFAULT 0,              -- de la visita, al momento de pedirlo
    pendientes         INT          NOT NULL DEFAULT 0,
    estado             ENUM('pendiente','aprobada','rechazada') NOT NULL DEFAULT 'pendiente',
    area_destino       VARCHAR(30)  NULL,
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
    KEY ix_reprog_os_solicitud (id_os, estado),
    KEY ix_reprog_os_estado (estado, solicitado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

SELECT 'Migración 161 (debe ser 1)' AS verificacion, COUNT(*) AS valor FROM information_schema.TABLES
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'reprogramacion_os_solicitud';
