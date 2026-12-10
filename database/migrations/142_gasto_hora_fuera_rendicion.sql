-- ============================================================
-- Migración 142 — Gastos sobre OS / OM finalizadas
--   hora_gasto      : hora (Lima) en que se registró el gasto; la fecha sigue en fecha_gasto. NULL en los gastos anteriores.
--   fuera_rendicion : 1 = se registró con la rendición ya cerrada o en una orden finalizada sin programación confirmada. El Jefe de Operaciones lo
--                     revisa aparte y NO entra en los totales ni en el saldo de la rendición.
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'gasto_viatico' AND COLUMN_NAME = 'hora_gasto'),
    'ALTER TABLE gasto_viatico ADD COLUMN hora_gasto TIME NULL AFTER fecha_gasto', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'gasto_viatico' AND COLUMN_NAME = 'fuera_rendicion'),
    'ALTER TABLE gasto_viatico ADD COLUMN fuera_rendicion TINYINT NOT NULL DEFAULT 0 AFTER hora_gasto', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
