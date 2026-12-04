-- ============================================================
-- SP_TextoPesoKg  (App Mobile — apoyo, NO es un endpoint · cómo se muestran la capacidad máxima, d y e)
-- El peso en kg como texto: "500 g" → "0.5 kg", "1,500 kg" → "1500 kg" (sin separador de miles ni ceros sobrantes). La lectura es la de SP_PesoEnKg.
-- Un texto sin número ("N.I") se devuelve como está; vacío → NULL. Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_TextoPesoKg;

DELIMITER $$

CREATE PROCEDURE SP_TextoPesoKg(
    IN  p_texto        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_texto_unidad VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_salida       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    DECLARE v_kg DECIMAL(18,7) DEFAULT NULL;

    CALL SP_PesoEnKg(p_texto, p_texto_unidad, v_kg);
    IF v_kg IS NULL THEN
        SET p_salida = NULLIF(TRIM(p_texto), '');
    ELSE
        SET p_salida = CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_kg AS CHAR))), ' kg');
    END IF;
END$$

DELIMITER ;
