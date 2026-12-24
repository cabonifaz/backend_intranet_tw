-- ============================================================
-- 158 · Capacidad, d y e editables por el técnico en campo
--   equipo_cliente.especificacion_ajustada_en_campo: 1 cuando el técnico cambió la capacidad, d o e desde la app (Ensayos y Calibración).
--   Con la marca, el alcance del equipo manda sobre el del suministro (SP_PesosEquipo). El cambio lo hace SP_AjustarEspecificacionEquipoMovil,
--   que deja constancia en auditoria_evento y avisa a Jefatura. IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'equipo_cliente' AND COLUMN_NAME = 'especificacion_ajustada_en_campo'),
    'ALTER TABLE equipo_cliente ADD COLUMN especificacion_ajustada_en_campo TINYINT(1) NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 158 · columna creada (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'equipo_cliente' AND COLUMN_NAME = 'especificacion_ajustada_en_campo';
