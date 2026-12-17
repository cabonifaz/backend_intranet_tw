-- ============================================================
-- 151 · M10 SSOMA · #4488 Envío al cliente por link de descarga (reunión 14/12/2026)
-- El correo ya no lleva adjuntos: lleva un link público con token (30 días) que descarga un ZIP con todos los documentos
-- vigentes de los dos bloques (proyecto de la OS + personal de los técnicos). El token se guarda en el envío, igual que
-- os_firma_enlace, para poder mostrar el link en el historial y regenerarlo cuando venza (no cuenta como reenvío).
--   modo_envio     adjuntos (envíos anteriores) | enlace
--   docs_enviados  [{tipo, id, requisito, tecnico, nombre, ruta, tamano}] lo que viaja en el ZIP (se sirve esa ruta exacta)
--   enlace_vence_en en UTC · descargas / ultima_descarga_en: cuántas veces el cliente bajó el ZIP
-- Idempotente.
-- ============================================================

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()
                           AND TABLE_NAME = 'ssoma_envio_cliente' AND COLUMN_NAME = 'modo_envio'),
    'ALTER TABLE ssoma_envio_cliente
        ADD COLUMN modo_envio           ENUM(''adjuntos'',''enlace'') NOT NULL DEFAULT ''adjuntos'' AFTER docs_adjuntos,
        ADD COLUMN docs_enviados        JSON         NULL AFTER modo_envio,
        ADD COLUMN token_enlace         VARCHAR(43)  CHARACTER SET ascii COLLATE ascii_bin NULL AFTER docs_enviados,
        ADD COLUMN enlace_vence_en      DATETIME     NULL AFTER token_enlace,
        ADD COLUMN enlace_regenerado_en DATETIME     NULL AFTER enlace_vence_en,
        ADD COLUMN descargas            INT          NOT NULL DEFAULT 0 AFTER enlace_regenerado_en,
        ADD COLUMN ultima_descarga_en   DATETIME     NULL AFTER descargas',
    'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE()
                           AND TABLE_NAME = 'ssoma_envio_cliente' AND INDEX_NAME = 'ux_ssoma_envio_token'),
    'ALTER TABLE ssoma_envio_cliente ADD UNIQUE KEY ux_ssoma_envio_token (token_enlace)',
    'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 151 ssoma_envio_cliente con enlace' AS verificacion,
       IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ssoma_envio_cliente'
           AND COLUMN_NAME IN ('modo_envio','docs_enviados','token_enlace','enlace_vence_en','enlace_regenerado_en','descargas','ultima_descarga_en')) = 7,
          'OK', 'REVISAR') AS estado;
