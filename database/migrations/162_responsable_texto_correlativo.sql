-- ============================================================
-- 162 · Responsable del correlativo escrito a mano
--   ticket_metrologia.responsable_texto: nombre libre (hasta 100 caracteres) cuando Jefatura de Metrología escribe un responsable que no es un usuario de la lista.
--   Si tiene valor, id_responsable queda NULL y ese texto es el que sale en los PDF y en la cabecera del informe. NULL = el responsable es la persona de id_responsable
--   (o el técnico solicitante en los tickets anteriores). IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'responsable_texto'),
    'ALTER TABLE ticket_metrologia ADD COLUMN responsable_texto VARCHAR(100) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 162 · columna creada (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'responsable_texto';
