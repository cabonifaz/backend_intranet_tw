-- ============================================================
-- Migración 154 — Checklist de pre-salida y demoras POR VISITA (programación parcial, fase 2). Pedido de Cristopher el 16/12/2026.
--   Con la OS por visitas (FN_OsPorVisitas = 1) cada visita prepara su salida y registra sus demoras:
--   1. checklist_presalida_os.id_programacion (NULL = ítem por OS, como antes).
--   2. demora_registro.id_programacion (NULL = demora por OS, como antes).
--   No mueve datos. IDEMPOTENTE.
-- ============================================================

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'checklist_presalida_os' AND COLUMN_NAME = 'id_programacion'),
    'ALTER TABLE checklist_presalida_os ADD COLUMN id_programacion BIGINT NULL AFTER id_os', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'demora_registro' AND COLUMN_NAME = 'id_programacion'),
    'ALTER TABLE demora_registro ADD COLUMN id_programacion BIGINT NULL AFTER id_os', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- ── Verificación ─────────────────────────────────────────────────────────────
SELECT 'Migración 154 (debe ser 2)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()
          AND ((TABLE_NAME = 'checklist_presalida_os' AND COLUMN_NAME = 'id_programacion')
            OR (TABLE_NAME = 'demora_registro'        AND COLUMN_NAME = 'id_programacion'))) AS valor;
