-- ============================================================
-- SP_ValidarEnlaceFirma  (apoyo, NO es un endpoint)
-- La regla, UNA sola vez, de cuándo un enlace de firma da acceso: existe, no se usó, no venció, la orden no está anulada y el cliente aún no firmó.
--   p_id_os queda NULL si no da acceso. p_id_usuario = el técnico que creó el enlace.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ValidarEnlaceFirma;

DELIMITER $$

CREATE PROCEDURE SP_ValidarEnlaceFirma(
    IN  p_token      VARCHAR(43) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_id_os      BIGINT,
    OUT p_id_usuario BIGINT
)
BEGIN
    SET p_id_os = NULL, p_id_usuario = NULL;
    SELECT e.id_os, e.creado_por INTO p_id_os, p_id_usuario
    FROM   os_firma_enlace e
    JOIN   orden_servicio os ON os.id_os = e.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
    WHERE  e.token = p_token AND e.usado_en IS NULL AND e.vence_en > UTC_TIMESTAMP()
      AND  NOT EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = e.id_os AND (k.firmado_en IS NOT NULL OR k.cerrada_en IS NOT NULL))
    LIMIT 1;
END$$

DELIMITER ;
