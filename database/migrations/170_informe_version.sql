-- ============================================================
-- 170 · Versiones del informe técnico original (#4522, observación del cliente 18/12/2026)
--   Revierte en parte la regla del 23/11/2026: el Supervisor / Jefe de Servicio Técnico (rt_editar) puede editar el informe original.
--   Máximo 2 versiones por informe:
--     version 1 = versión del técnico (foto JSON del informe tal como lo dejó la app, se toma en la PRIMERA edición del supervisor; inmutable).
--     version 2 = versión del supervisor (las tablas vivas del informe; aquí queda quién y cuándo editó y la foto JSON tras cada guardado).
--   Reeditar sobrescribe la versión 2 (no hay v3). Lo escribe SP_GuardarInformeTecnico; lo lee SP_ObtenerVersionesInformeTecnico.
--   No cambia datos existentes. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS informe_version (
    id_version      BIGINT       NOT NULL AUTO_INCREMENT,
    id_informe      BIGINT       NOT NULL,
    version         TINYINT      NOT NULL,
    datos_json      JSON         NOT NULL,
    editado_por     BIGINT       NULL,
    editado_en      DATETIME     NULL,
    creado_en       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por      BIGINT       NULL,
    modificado_en   DATETIME     NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por  BIGINT       NULL,
    PRIMARY KEY (id_version),
    UNIQUE KEY ux_informe_version (id_informe, version)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

SELECT 'Migración 170 · tabla informe_version (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'informe_version';
