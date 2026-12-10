-- ============================================================
-- SP_EvaluarPlacaForzada  (App Mobile — qué cambiaría al aprobar una foto de placa forzada · SOLO LECTURA)
--   Aplica solo si la foto de placa está forzada, vigente y la IA leyó una serie DISTINTA a la del equipo (regla de SP_RegistrarEvidenciaMovil).
--   p_id_otro: equipo registrado del mismo cliente (mismo cliente o RUC) que tiene esa serie. NULL = no existe: se corrige la ficha actual.
--   p_texto: lo que se le muestra a Jefatura antes de decidir.
-- Sin resultados: solo parámetros de salida.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EvaluarPlacaForzada;

DELIMITER $$

CREATE PROCEDURE SP_EvaluarPlacaForzada(
    IN  p_id_evidencia BIGINT,
    OUT p_aplica       TINYINT,
    OUT p_id_os        BIGINT,
    OUT p_id_equipo    BIGINT,
    OUT p_id_otro      BIGINT,
    OUT p_serie        VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_marca        VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_modelo       VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_capacidad    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_texto        VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_json      LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cliente   BIGINT DEFAULT NULL;
    DECLARE v_ruc       VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_serie_act VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_marca_act VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_mod_act   VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_codigo    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cap_ia    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cap_act   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_d         VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif     VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_token     VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_kg        DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_mayor_kg  DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_txt       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro_cod  VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro_nom  VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_i         INT DEFAULT 1;

    SET p_aplica = 0, p_id_os = NULL, p_id_equipo = NULL, p_id_otro = NULL, p_serie = NULL, p_marca = NULL, p_modelo = NULL, p_capacidad = NULL, p_texto = NULL;

    SELECT f.id_os, f.id_equipo, f.resultado_ia
    INTO   p_id_os, p_id_equipo, v_json
    FROM   evidencia_fotografica f
    WHERE  f.id_evidencia = p_id_evidencia AND f.codigo = 'placa' AND f.override_aprobado = 1 AND f.vigente = 1 AND f.eliminado_en IS NULL
      AND  f.motivo_rechazo_ia LIKE 'La serie de la placa (%) no coincide con la del equipo%';
    IF p_id_equipo IS NULL OR v_json IS NULL OR JSON_VALID(v_json) = 0 THEN
        LEAVE proc;
    END IF;

    SET p_serie  = LEFT(IF(JSON_TYPE(JSON_EXTRACT(v_json, '$.serie')) = 'STRING', NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.serie'))), ''), NULL), 80);
    SET p_marca  = LEFT(IF(JSON_TYPE(JSON_EXTRACT(v_json, '$.marca')) = 'STRING', NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.marca'))), ''), NULL), 80);
    SET p_modelo = LEFT(IF(JSON_TYPE(JSON_EXTRACT(v_json, '$.modelo')) = 'STRING', NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.modelo'))), ''), NULL), 80);
    SET v_cap_ia = LEFT(LOWER(IF(JSON_TYPE(JSON_EXTRACT(v_json, '$.capacidad')) = 'STRING', NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.capacidad'))), ''), NULL)), 200);

    SELECT NULLIF(TRIM(ec.num_serie), ''), ec.marca, ec.modelo, ec.codigo_tw INTO v_serie_act, v_marca_act, v_mod_act, v_codigo
    FROM   equipo_cliente ec WHERE ec.id_equipo = p_id_equipo;
    IF p_serie IS NULL OR UPPER(REGEXP_REPLACE(IFNULL(p_serie, ''), '[^A-Za-z0-9]', '')) = '' OR UPPER(REGEXP_REPLACE(IFNULL(p_serie, ''), '[^A-Za-z0-9]', '')) = UPPER(REGEXP_REPLACE(IFNULL(v_serie_act, ''), '[^A-Za-z0-9]', '')) THEN
        LEAVE proc;     -- sin serie legible, o la ficha ya se corrigió
    END IF;
    SET p_aplica = 1;

    SELECT os.id_cliente, NULLIF(TRIM(c.ruc), '') INTO v_cliente, v_ruc
    FROM   orden_servicio os LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
    WHERE  os.id_os = p_id_os;

    SELECT ec.id_equipo, ec.codigo_tw, TRIM(CONCAT(IFNULL(ec.marca, ''), ' ', IFNULL(ec.modelo, '')))
    INTO   p_id_otro, v_otro_cod, v_otro_nom
    FROM   equipo_cliente ec
    WHERE  ec.SoftDelete = 0 AND ec.id_equipo <> p_id_equipo
      AND  (ec.id_cliente = v_cliente
            OR (v_ruc IS NOT NULL AND ec.id_cliente IN (SELECT c2.id_cliente FROM cliente c2 WHERE NULLIF(TRIM(c2.ruc), '') = v_ruc)))
      AND  UPPER(REGEXP_REPLACE(IFNULL(ec.num_serie, ''), '[^A-Za-z0-9]', '')) = UPPER(REGEXP_REPLACE(IFNULL(p_serie, ''), '[^A-Za-z0-9]', ''))
    ORDER BY (ec.es_activo = 1) DESC, (UPPER(REGEXP_REPLACE(IFNULL(ec.marca, ''), '[^A-Za-z0-9]', '')) = UPPER(REGEXP_REPLACE(IFNULL(p_marca, ''), '[^A-Za-z0-9]', ''))) DESC, (UPPER(REGEXP_REPLACE(IFNULL(ec.modelo, ''), '[^A-Za-z0-9]', '')) = UPPER(REGEXP_REPLACE(IFNULL(p_modelo, ''), '[^A-Za-z0-9]', ''))) DESC, ec.id_equipo
    LIMIT 1;

    IF p_id_otro IS NOT NULL THEN
        SET p_texto = LEFT(CONCAT('Al aprobar, el equipo del servicio cambia de ', IFNULL(v_codigo, 'actual'), ' a ', IFNULL(v_otro_cod, 'el de la placa'),
                                  IF(IFNULL(v_otro_nom, '') = '', '', CONCAT(' (', v_otro_nom, ')')), ', N/S ', p_serie,
                                  ': las fotos y datos ya registrados pasan a ese equipo.'), 500);
        LEAVE proc;
    END IF;

    -- Capacidad: la mayor cantidad con unidad que se lee en la placa, solo si difiere de la actual
    IF v_cap_ia IS NOT NULL THEN
        cantidades: LOOP
            SET v_token = REGEXP_SUBSTR(v_cap_ia, '[0-9]+(( [0-9]{3})+|(,[0-9]{3})+)?([.,][0-9]+)? *(mg|kg|g|t)(?![a-z])', 1, v_i);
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
    IF v_mayor_kg IS NOT NULL THEN
        CALL SP_PesosEquipo(p_id_equipo, v_cap_act, v_d, v_verif);
        CALL SP_TextoPesoKg(CONCAT(CAST(v_mayor_kg AS CHAR), ' kg'), NULL, v_txt);
        IF NOT (v_txt <=> v_cap_act) THEN
            SET p_capacidad = LEFT(v_txt, 40);
        END IF;
    END IF;

    IF UPPER(REGEXP_REPLACE(IFNULL(p_marca, ''), '[^A-Za-z0-9]', '')) IN ('', UPPER(REGEXP_REPLACE(IFNULL(v_marca_act, ''), '[^A-Za-z0-9]', ''))) THEN SET p_marca = NULL; END IF;
    IF UPPER(REGEXP_REPLACE(IFNULL(p_modelo, ''), '[^A-Za-z0-9]', '')) IN ('', UPPER(REGEXP_REPLACE(IFNULL(v_mod_act, ''), '[^A-Za-z0-9]', ''))) THEN SET p_modelo = NULL; END IF;

    SET p_texto = LEFT(CONCAT('Ningún equipo del cliente tiene la serie ', p_serie, ': al aprobar se corrige la ficha de ', IFNULL(v_codigo, 'este equipo'),
                              ' · N/S ', IFNULL(v_serie_act, '—'), ' → ', p_serie,
                              IF(p_marca IS NULL, '', CONCAT(' · marca ', IFNULL(v_marca_act, '—'), ' → ', p_marca)),
                              IF(p_modelo IS NULL, '', CONCAT(' · modelo ', IFNULL(v_mod_act, '—'), ' → ', p_modelo)),
                              IF(p_capacidad IS NULL, '', CONCAT(' · capacidad ', IFNULL(v_cap_act, '—'), ' → ', p_capacidad))), 500);
END$$

DELIMITER ;
