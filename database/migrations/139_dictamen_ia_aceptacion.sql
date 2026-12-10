-- ============================================================
-- Migración 139 — #4480 (08/12/2026) Validar con IA la evidencia de aceptación del cliente
--   seguimiento_comercial.dictamen_ia: dictamen de la IA sobre la evidencia con la que se registró la aceptación
--   { estado: aprobada | omitida, aceptacionDetectada, nivelConfianza, motivo, fechaAceptacion, citaTextual, motor, archivosNoLeidos }.
--   "omitida" = la IA no respondió y la aceptación se registró sin validar (queda para revisión del jefe).
--   Lo guarda SP_GuardarDictamenIaAceptacion después del cierre. NULL = aceptación anterior a #4480 o sin evidencia por la API.
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS
                           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_comercial' AND COLUMN_NAME = 'dictamen_ia'),
               'ALTER TABLE seguimiento_comercial ADD COLUMN dictamen_ia JSON NULL',
               'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
