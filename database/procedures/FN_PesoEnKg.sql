-- ============================================================
-- FN_PesoEnKg  (App Mobile — capacidad máxima, d y e SIEMPRE en kg)
-- Lee un peso escrito como texto libre y lo devuelve en kilogramos, UNA sola vez: "0,5" es decimal; "1,500" y "80 000" son miles.
-- La unidad es la escrita en el texto (mg, g, kg, t); si no tiene, la de p_texto_unidad (el alcance del equipo); si tampoco, kg. Sin número → NULL.
-- El número se arma con la parte entera y la decimal por separado: convertir directamente un texto con punto ("0.5") a DECIMAL devolvía 0 en el servidor.
-- ============================================================
DROP FUNCTION IF EXISTS FN_PesoEnKg;

DELIMITER $$

CREATE FUNCTION FN_PesoEnKg(
    p_texto        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    p_texto_unidad VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
) RETURNS DECIMAL(18,7)
DETERMINISTIC
NO SQL
BEGIN
    DECLARE v_txt VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT TRIM(IFNULL(p_texto, ''));
    DECLARE v_num VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ent VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_dec VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_un  VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    SET v_num = NULLIF(REGEXP_SUBSTR(IF(REGEXP_LIKE(v_txt, '^[0-9]+,[0-9]{1,2}([^0-9]|$)'), REPLACE(v_txt, ',', '.'), REPLACE(REPLACE(v_txt, ',', ''), ' ', '')), '[0-9]+([.][0-9]+)?'), '');
    IF v_num IS NULL THEN
        RETURN NULL;
    END IF;

    SET v_ent = LEFT(SUBSTRING_INDEX(v_num, '.', 1), 11);
    SET v_dec = IF(LOCATE('.', v_num) > 0, LEFT(SUBSTRING_INDEX(v_num, '.', -1), 9), '');
    SET v_un  = LOWER(COALESCE(NULLIF(REGEXP_SUBSTR(v_txt, '[A-Za-z]+'), ''), NULLIF(REGEXP_SUBSTR(IFNULL(p_texto_unidad, ''), '[A-Za-z]+'), ''), 'kg'));

    RETURN (CAST(v_ent AS UNSIGNED) + IF(v_dec = '', 0, CAST(v_dec AS UNSIGNED) / POW(10, CHAR_LENGTH(v_dec))))
           * CASE v_un WHEN 'g' THEN 0.001 WHEN 'mg' THEN 0.000001 WHEN 't' THEN 1000 ELSE 1 END;
END$$

DELIMITER ;
