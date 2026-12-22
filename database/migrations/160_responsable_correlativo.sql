-- ============================================================
-- 160 · Responsable del correlativo
--   ticket_metrologia.id_responsable: el metrólogo que figura como responsable en los PDF del documento (informe técnico, hoja de cabecera, certificado).
--   Al asignar el correlativo queda el técnico solicitante; Jefatura de Metrología puede cambiarlo (SP_EditarCorrelativoMovil) mientras el correlativo no se use.
--   NULL = el técnico solicitante (tickets anteriores). IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'id_responsable'),
    'ALTER TABLE ticket_metrologia ADD COLUMN id_responsable BIGINT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 160 · columna creada (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'id_responsable';
