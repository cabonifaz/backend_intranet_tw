-- ============================================================
-- 169 · Programación por cantidad mínima de equipos (#4520, observación del cliente 18/12/2026; reversa parcial del #4509)
--   programacion.equipos_minimos: cantidad mínima de equipos que el técnico debe atender en esa visita. NULL = programación por
--   equipos elegidos (flujo anterior, sigue igual). Con un mínimo, la programación no elige equipos al crearse:
--   programacion_equipo pasa a ser "equipos que el técnico TOMÓ en la app" para esa visita, y el técnico puede pasarse del mínimo.
--   El cálculo de equipos pendientes por programar está en FN_EquipoPendienteProgramar. No cambia datos existentes. IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'equipos_minimos'),
    'ALTER TABLE programacion ADD COLUMN equipos_minimos INT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 169 · columna creada (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'equipos_minimos';
