-- ============================================================
-- SP_ValidarEnlaceFirma  (apoyo, NO es un endpoint)
-- La regla, UNA sola vez, de cuándo un enlace de firma da acceso: existe, no se usó, no venció, la orden no está anulada, el servicio no está cerrado y falta
--   la firma que pide: la del cliente en la constancia (clave NULL) o la del responsable de esos informes (clave).
--   p_id_os queda NULL si no da acceso. p_id_usuario = el técnico que creó el enlace.
--   p_id_programacion = la visita del enlace (programación parcial, os_firma_enlace.id_programacion; NULL = enlace por OS). Cerrado y firmado se
--   miden en la constancia de ESA visita.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ValidarEnlaceFirma;

DELIMITER $$

CREATE PROCEDURE SP_ValidarEnlaceFirma(
    IN  p_token      VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin,
    OUT p_id_os      BIGINT,
    OUT p_id_usuario BIGINT,
    OUT p_clave      VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_id_programacion BIGINT
)
BEGIN
    SET p_id_os = NULL, p_id_usuario = NULL, p_clave = NULL, p_id_programacion = NULL;
    SELECT e.id_os, e.creado_por, e.clave, e.id_programacion INTO p_id_os, p_id_usuario, p_clave, p_id_programacion
    FROM   os_firma_enlace e
    JOIN   orden_servicio os ON os.id_os = e.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
    WHERE  e.token = p_token AND e.usado_en IS NULL AND e.vence_en > UTC_TIMESTAMP()
      AND  NOT EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = e.id_os AND k.clave_visita = IFNULL(e.id_programacion, 0)
                         AND (k.cerrada_en IS NOT NULL OR (e.clave IS NULL AND k.firmado_en IS NOT NULL)))
      AND  NOT EXISTS (SELECT 1 FROM os_firma_responsable f WHERE f.id_os = e.id_os AND f.clave = e.clave AND f.modo IN ('dispositivo', 'fisico'))
    LIMIT 1;
    IF p_id_os IS NULL THEN SET p_id_programacion = NULL; END IF;
END$$

DELIMITER ;
