-- ============================================================
-- FN_CapacidadEquipo  (App Mobile — "Capacidad Máxima")
-- Capacidad máxima de un equipo del cliente, como texto SIEMPRE en kg ("1500 kg"). Regla, UNA sola vez:
--   1. Equipo bloqueado para certificación y con alcance propio: manda el del equipo (solo Metrología lo cambia).
--   2. Si no, el campo "Alcance / Capacidad" del suministro enlazado al equipo (suministros.alcance).
--   3. Si el equipo no tiene suministro, o ese campo está vacío o no tiene un número legible, el "Alcance Máximo" del equipo.
-- El campo del suministro es texto libre ("5 000 kg", "hasta 30 kg · 0 a 6000 g"): se toma la MAYOR de las cantidades con unidad (mg, g, kg, t);
-- si es solo un número, se asume kg. La lectura y la conversión a kg son las de FN_PesoEnKg / FN_TextoPesoKg. Solo lectura.
-- ============================================================
DROP FUNCTION IF EXISTS FN_CapacidadEquipo;

DELIMITER $$

CREATE FUNCTION FN_CapacidadEquipo(
    p_id_equipo BIGINT
) RETURNS VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
READS SQL DATA
BEGIN
    DECLARE v_equipo    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sumin     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_bloqueado TINYINT DEFAULT 0;
    DECLARE v_token     VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_kg        DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_mayor_kg  DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_i         INT DEFAULT 1;

    SELECT NULLIF(TRIM(ec.alcance_maximo), ''), NULLIF(TRIM(su.alcance), ''), IFNULL(ec.bloqueado_para_servicios, 0)
    INTO   v_equipo, v_sumin, v_bloqueado
    FROM   equipo_cliente ec
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro AND su.eliminado_en IS NULL
    WHERE  ec.id_equipo = p_id_equipo
    LIMIT 1;

    IF v_sumin IS NULL OR (v_bloqueado = 1 AND v_equipo IS NOT NULL) THEN
        RETURN LEFT(FN_TextoPesoKg(v_equipo, NULL), 40);
    END IF;

    -- Minúsculas y espacios "duros" (al pegar desde Word o Excel) como espacios normales
    SET v_sumin = TRIM(LOWER(REPLACE(v_sumin, CONVERT(UNHEX('C2A0') USING utf8mb4), ' ')));
    IF REGEXP_LIKE(v_sumin, '^[0-9]+([ .,][0-9]+)*$') THEN
        SET v_sumin = CONCAT(v_sumin, ' kg');
    END IF;

    cantidades: LOOP
        SET v_token = REGEXP_SUBSTR(v_sumin, '[0-9]+(( [0-9]{3})+|(,[0-9]{3})+)?([.,][0-9]+)? *(mg|kg|g|t)(?![a-z])', 1, v_i);
        IF v_token IS NULL OR v_token = '' THEN
            LEAVE cantidades;
        END IF;

        SET v_kg = FN_PesoEnKg(v_token, NULL);
        IF v_mayor_kg IS NULL OR v_kg > v_mayor_kg THEN
            SET v_mayor_kg = v_kg;
        END IF;

        SET v_i = v_i + 1;
    END LOOP;

    RETURN LEFT(FN_TextoPesoKg(IF(v_mayor_kg IS NULL, v_equipo, CONCAT(CAST(v_mayor_kg AS CHAR), ' kg')), NULL), 40);
END$$

DELIMITER ;
