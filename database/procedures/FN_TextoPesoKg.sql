-- ============================================================
-- FN_TextoPesoKg  (App Mobile — cómo se muestran la capacidad máxima, d y e)
-- El peso en kg como texto: "500 g" → "0.5 kg", "1,500 kg" → "1500 kg" (sin separador de miles ni ceros sobrantes). La lectura es la de FN_PesoEnKg.
-- Un texto sin número ("N.I") se devuelve como está; vacío → NULL.
-- ============================================================
DROP FUNCTION IF EXISTS FN_TextoPesoKg;

DELIMITER $$

CREATE FUNCTION FN_TextoPesoKg(
    p_texto        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    p_texto_unidad VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
) RETURNS VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
DETERMINISTIC
NO SQL
BEGIN
    DECLARE v_kg DECIMAL(18,7) DEFAULT FN_PesoEnKg(p_texto, p_texto_unidad);

    IF v_kg IS NULL THEN
        RETURN NULLIF(TRIM(p_texto), '');
    END IF;
    RETURN CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_kg AS CHAR))), ' kg');
END$$

DELIMITER ;
