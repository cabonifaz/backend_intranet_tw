-- ============================================================
-- Migración 155 — propuesta_item.descripcion de 300 a 2000 caracteres. Bug reportado por Jazir el 16/12/2026.
--   Un suministro con 2 procedimientos arma una descripción (nombre + Prcdmt 1 + Prcdmt 2) de más de 300 caracteres: el JSON_TABLE de
--   SP_GuardarPropuesta la convertía en NULL sin avisar y se guardaba vacía (luego no se podía emitir la propuesta).
--   No cambia datos. IDEMPOTENTE.
-- ============================================================

SET @sql := IF((SELECT CHARACTER_MAXIMUM_LENGTH FROM information_schema.COLUMNS
                WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'propuesta_item' AND COLUMN_NAME = 'descripcion') < 2000,
    'ALTER TABLE propuesta_item MODIFY COLUMN descripcion VARCHAR(2000) NOT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- ── Verificación ─────────────────────────────────────────────────────────────
SELECT 'Migración 155 (debe ser 2000)' AS verificacion,
       (SELECT CHARACTER_MAXIMUM_LENGTH FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'propuesta_item' AND COLUMN_NAME = 'descripcion') AS valor;
