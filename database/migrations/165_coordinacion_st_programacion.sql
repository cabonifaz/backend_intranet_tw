-- ============================================================
-- 165 · Confirmación de Servicio Técnico al programar una OS con venta (#4519, observación del cliente 18/12/2026)
--   programacion.coordinacion_st_confirmada_en / _por: el asistente de Operaciones confirmó con Servicio Técnico la disponibilidad
--   de los suministros (clase Equipo, Instrumento o Pesa) antes de programar. Lo escribe SP_CrearProgramacion. IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'coordinacion_st_confirmada_en'),
    'ALTER TABLE programacion ADD COLUMN coordinacion_st_confirmada_en DATETIME NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'coordinacion_st_confirmada_por'),
    'ALTER TABLE programacion ADD COLUMN coordinacion_st_confirmada_por BIGINT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 165 · columnas creadas (debe ser 2)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion'
  AND  COLUMN_NAME IN ('coordinacion_st_confirmada_en', 'coordinacion_st_confirmada_por');
