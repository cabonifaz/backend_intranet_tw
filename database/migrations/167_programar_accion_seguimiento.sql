-- ============================================================
-- 167 · Programar acción del seguimiento (#4515 extra, 24/12/2026)
--   seguimiento_accion_automatica guarda también las acciones que el comercial agenda desde "Programar acción"
--   (SP_ProgramarAccionSeguimiento): origen = manual, semana NULL, detalle y minutos_antes (aviso anticipado).
--   Las semanales de la migración 163 quedan con origen = automatica.
--   seguimiento_recordatorio.origen suma el valor programada: el aviso N minutos antes lo manda el worker de recordatorios
--   (cada minuto) con id_origen = id_accion_auto. IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_accion_automatica' AND COLUMN_NAME = 'origen'),
    'ALTER TABLE seguimiento_accion_automatica ADD COLUMN origen VARCHAR(12) NOT NULL DEFAULT ''automatica'' AFTER id_propuesta', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_accion_automatica' AND COLUMN_NAME = 'detalle'),
    'ALTER TABLE seguimiento_accion_automatica ADD COLUMN detalle VARCHAR(200) NULL AFTER id_responsable', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_accion_automatica' AND COLUMN_NAME = 'minutos_antes'),
    'ALTER TABLE seguimiento_accion_automatica ADD COLUMN minutos_antes INT NULL AFTER detalle', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_accion_automatica' AND COLUMN_NAME = 'semana' AND IS_NULLABLE = 'NO'),
    'ALTER TABLE seguimiento_accion_automatica MODIFY COLUMN semana TINYINT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_recordatorio' AND COLUMN_NAME = 'origen' AND COLUMN_TYPE NOT LIKE '%programada%'),
    'ALTER TABLE seguimiento_recordatorio MODIFY COLUMN origen ENUM(''registro'',''reprogramacion'',''envio'',''programada'') NOT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 167 · columnas nuevas (debe ser 3)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_accion_automatica'
  AND  COLUMN_NAME IN ('origen', 'detalle', 'minutos_antes')
UNION ALL
SELECT 'Migración 167 · semana acepta NULL (debe ser 1)', COUNT(*)
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_accion_automatica'
  AND  COLUMN_NAME = 'semana' AND IS_NULLABLE = 'YES'
UNION ALL
SELECT 'Migración 167 · recordatorio programada (debe ser 1)', COUNT(*)
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_recordatorio'
  AND  COLUMN_NAME = 'origen' AND COLUMN_TYPE LIKE '%programada%';
