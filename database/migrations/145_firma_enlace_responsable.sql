-- ============================================================
-- Migración 145 — El enlace de firma también sirve para que un RESPONSABLE firme sus informes.
--   os_firma_enlace.clave: NULL = conformidad de la constancia (todo el servicio) · con valor = solo los informes de ese responsable. IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_firma_enlace' AND COLUMN_NAME = 'clave'),
    'ALTER TABLE os_firma_enlace ADD COLUMN clave CHAR(32) NULL AFTER id_os', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
