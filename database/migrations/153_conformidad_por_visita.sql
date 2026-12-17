-- ============================================================
-- Migración 153 — Conformidad del cliente POR VISITA (programación parcial, fase 3). Acordado con Jazir el 16/12/2026.
--   Con programación parcial una OS se atiende en N visitas (programaciones), cada una con sus equipos, técnicos, fecha e informes:
--   el cliente firma la conformidad al cerrar cada visita. La conformidad (os_constancia) y su enlace de firma (os_firma_enlace)
--   pasan a colgar de la programación.
--   1. os_constancia.id_programacion (NULL = constancia por OS, la de antes) + clave_visita (generada: IFNULL(id_programacion, 0))
--      y la llave única pasa de (id_os) a (id_os, clave_visita): una constancia por visita; la fila por OS sigue siendo única.
--   2. os_firma_enlace.id_programacion (NULL = enlace por OS, el de antes).
--   No mueve datos: las constancias existentes quedan por OS (id_programacion NULL) y los SPs actuales de la app siguen igual
--   hasta que se adapten a la visita. IDEMPOTENTE.
-- ============================================================

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_constancia' AND COLUMN_NAME = 'id_programacion'),
    'ALTER TABLE os_constancia ADD COLUMN id_programacion BIGINT NULL AFTER id_os', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_constancia' AND COLUMN_NAME = 'clave_visita'),
    'ALTER TABLE os_constancia ADD COLUMN clave_visita BIGINT AS (IFNULL(id_programacion, 0)) STORED AFTER id_programacion', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_constancia' AND INDEX_NAME = 'ux_constancia_os_visita'),
    'ALTER TABLE os_constancia ADD UNIQUE KEY ux_constancia_os_visita (id_os, clave_visita)', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(EXISTS (SELECT 1 FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_constancia' AND INDEX_NAME = 'ux_constancia_os'),
    'ALTER TABLE os_constancia DROP INDEX ux_constancia_os', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_firma_enlace' AND COLUMN_NAME = 'id_programacion'),
    'ALTER TABLE os_firma_enlace ADD COLUMN id_programacion BIGINT NULL AFTER id_os', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- ── Verificación ─────────────────────────────────────────────────────────────
SELECT 'Migración 153 (debe ser 4)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_constancia'
          AND COLUMN_NAME IN ('id_programacion', 'clave_visita'))
     + (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_firma_enlace'
          AND COLUMN_NAME = 'id_programacion')
     + (SELECT COUNT(DISTINCT INDEX_NAME) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_constancia'
          AND INDEX_NAME = 'ux_constancia_os_visita') AS valor;
