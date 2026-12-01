-- ============================================================
-- Migración 129 — App móvil: "Pedir correlativo anticipado" (Servicio Programado)
--   El técnico, ya EN RUTA a la planta, elige el objetivo (equipo) y pide su correlativo a Metrología antes de llegar.
--   ticket_metrologia.anticipado = 1 marca esos tickets para que Jefatura sepa que se pidieron en ruta (antes de los ensayos).
--   Usar el correlativo en el informe sigue exigiendo ensayos finalizados (SP_GuardarCertificadoMovil no cambia).
--   No borra ni cambia datos existentes (los tickets previos quedan con 0). IDEMPOTENTE.
-- ============================================================

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'anticipado'),
    'ALTER TABLE ticket_metrologia ADD COLUMN anticipado TINYINT(1) NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- Verificación (solo lectura): debe ser 1
SELECT 'Columna ticket_metrologia.anticipado (debe ser 1)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'anticipado') AS valor;
