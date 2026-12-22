-- ============================================================
-- SP_PesosEquipo  (App Mobile — apoyo, NO es un endpoint)
-- Capacidad máxima, división mínima (d) y división de verificación de un equipo del cliente, como texto SIEMPRE en kg. Regla de la capacidad, UNA sola vez:
--   1. Equipo con alcance propio y bloqueado para certificación (solo Metrología lo cambia), registrado en campo (lo escribió el técnico al registrarlo) o con la capacidad ajustada por el técnico en campo: manda el del equipo.
--   2. Si no, el campo "Alcance / Capacidad" del suministro enlazado al equipo (suministros.alcance).
--   3. Si el equipo no tiene suministro, o ese campo está vacío o no tiene un número legible, el "Alcance Máximo" del equipo.
-- El campo del suministro es texto libre ("5 000 kg", "hasta 30 kg · 0 a 6000 g"): se toma la MAYOR de las cantidades con unidad (mg, g, kg, t);
-- si es solo un número, se asume kg. d y la de verificación usan su propia unidad; si no la tienen, la del alcance del equipo. Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PesosEquipo;

DELIMITER $$

CREATE PROCEDURE SP_PesosEquipo(
    IN  p_id_equipo BIGINT,
    OUT p_capacidad VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_d         VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_verif     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    DECLARE v_equipo    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_min       VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ver       VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sumin     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_bloqueado TINYINT DEFAULT 0;
    DECLARE v_campo     TINYINT DEFAULT 0;
    DECLARE v_ajustado  TINYINT DEFAULT 0;
    DECLARE v_token     VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_txt       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_kg        DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_mayor_kg  DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_i         INT DEFAULT 1;

    SET p_capacidad = NULL, p_d = NULL, p_verif = NULL;

    SELECT NULLIF(TRIM(ec.alcance_maximo), ''), ec.division_minima, ec.division_verif, NULLIF(TRIM(su.alcance), ''), IFNULL(ec.bloqueado_para_servicios, 0), IFNULL(ec.registrado_en_campo, 0), IFNULL(ec.especificacion_ajustada_en_campo, 0)
    INTO   v_equipo, v_min, v_ver, v_sumin, v_bloqueado, v_campo, v_ajustado
    FROM   equipo_cliente ec
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro AND su.eliminado_en IS NULL
    WHERE  ec.id_equipo = p_id_equipo
    LIMIT 1;

    IF v_sumin IS NOT NULL AND NOT ((v_bloqueado = 1 OR v_campo = 1 OR v_ajustado = 1) AND v_equipo IS NOT NULL) THEN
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

            CALL SP_PesoEnKg(v_token, NULL, v_kg);
            IF v_mayor_kg IS NULL OR v_kg > v_mayor_kg THEN
                SET v_mayor_kg = v_kg;
            END IF;

            SET v_i = v_i + 1;
        END LOOP;
    END IF;

    CALL SP_TextoPesoKg(IF(v_mayor_kg IS NULL, v_equipo, CONCAT(CAST(v_mayor_kg AS CHAR), ' kg')), NULL, v_txt);
    SET p_capacidad = LEFT(v_txt, 40);
    CALL SP_TextoPesoKg(v_min, v_equipo, v_txt);
    SET p_d = LEFT(v_txt, 40);
    CALL SP_TextoPesoKg(v_ver, COALESCE(v_equipo, v_min), v_txt);
    SET p_verif = LEFT(v_txt, 40);
END$$

DELIMITER ;
