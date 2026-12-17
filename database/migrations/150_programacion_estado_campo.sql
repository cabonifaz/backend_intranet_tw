-- ============================================================
-- Migración 150 — Programación parcial, fase 2 (app móvil por programación). Acordado con Cristopher el 15/12/2026.
--   1. programacion: estado de campo por programación (traslado, llegada, fin) para que la app no escriba la OS entera:
--      estado_campo (programada · en_ruta · en_ejecucion · finalizada), hora_llegada_real, latitud_llegada, longitud_llegada,
--      hora_fin_real, y cerrada_en / cerrada_por para el cierre por visita (fase 3, cuando el cliente lo confirme).
--      El estado de la OS lo deriva SP_RecalcularEstadoOsProgramaciones a partir de sus programaciones.
--   2. evento_campo.id_programacion (NULL = evento anterior o de una OS sin programación).
--   3. Carga inicial: las programaciones activas toman el estado de campo y la llegada / fin que hoy tiene su OS.
--   No borra datos. IDEMPOTENTE.
-- ============================================================

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'estado_campo'),
    'ALTER TABLE programacion ADD COLUMN estado_campo ENUM(''programada'',''en_ruta'',''en_ejecucion'',''finalizada'') NOT NULL DEFAULT ''programada'' AFTER estado', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'hora_llegada_real'),
    'ALTER TABLE programacion ADD COLUMN hora_llegada_real TIME NULL AFTER hora_fin_estimada', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'latitud_llegada'),
    'ALTER TABLE programacion ADD COLUMN latitud_llegada DECIMAL(10,7) NULL AFTER hora_llegada_real', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'longitud_llegada'),
    'ALTER TABLE programacion ADD COLUMN longitud_llegada DECIMAL(10,7) NULL AFTER latitud_llegada', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'hora_fin_real'),
    'ALTER TABLE programacion ADD COLUMN hora_fin_real TIME NULL AFTER longitud_llegada', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'cerrada_en'),
    'ALTER TABLE programacion ADD COLUMN cerrada_en DATETIME NULL AFTER hora_fin_real', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion' AND COLUMN_NAME = 'cerrada_por'),
    'ALTER TABLE programacion ADD COLUMN cerrada_por BIGINT NULL AFTER cerrada_en', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_campo' AND COLUMN_NAME = 'id_programacion'),
    'ALTER TABLE evento_campo ADD COLUMN id_programacion BIGINT NULL AFTER id_os', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_campo' AND INDEX_NAME = 'ix_evento_campo_programacion'),
    'ALTER TABLE evento_campo ADD KEY ix_evento_campo_programacion (id_programacion)', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- ── Carga inicial: programaciones activas con el estado de campo de su OS ──
UPDATE programacion pr
JOIN   orden_servicio os ON os.id_os = pr.id_os AND os.eliminado_en IS NULL
SET    pr.estado_campo      = CASE WHEN os.estado = 'en_ruta' THEN 'en_ruta'
                                   WHEN os.estado IN ('en_ejecucion', 'pausada', 'bloqueada') THEN 'en_ejecucion'
                                   WHEN os.estado = 'finalizada' THEN 'finalizada'
                                   ELSE 'programada' END,
       pr.hora_llegada_real = os.hora_llegada_real,
       pr.latitud_llegada   = os.latitud_llegada,
       pr.longitud_llegada  = os.longitud_llegada,
       pr.hora_fin_real     = os.hora_fin_real
WHERE  pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
  AND  pr.estado_campo = 'programada' AND pr.hora_llegada_real IS NULL AND pr.hora_fin_real IS NULL
  AND  os.estado IN ('en_ruta', 'en_ejecucion', 'pausada', 'bloqueada', 'finalizada');

-- ── Verificación ─────────────────────────────────────────────────────────────
SELECT 'Migración 150 columnas (debe ser 8)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'programacion'
          AND COLUMN_NAME IN ('estado_campo', 'hora_llegada_real', 'latitud_llegada', 'longitud_llegada', 'hora_fin_real',
                              'cerrada_en', 'cerrada_por'))
     + (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_campo'
          AND COLUMN_NAME = 'id_programacion') AS valor;
