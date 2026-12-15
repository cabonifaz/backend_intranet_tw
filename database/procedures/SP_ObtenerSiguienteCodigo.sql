-- Próximo código de una ficha en modo "nuevo" (transversal, reunión 02-oct).
-- Es REFERENCIAL: el definitivo se asigna al guardar (otro usuario puede guardar antes).
--   p_entidad: requerimiento (áreas no auditadas) | requerimiento_metrologia (auditado, 5000+) | propuesta | suministro | equipo_cliente
DROP PROCEDURE IF EXISTS SP_ObtenerSiguienteCodigo;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerSiguienteCodigo(
    IN p_entidad VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    DECLARE v_codigo VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_n      BIGINT;

    IF p_entidad IN ('requerimiento', 'requerimiento_metrologia') THEN
        -- #4 reunión 14/12: Metrología (auditado) desde 5000; las demás áreas de 1 a 4999 (mismo cálculo que SP_GuardarRequerimiento)
        SELECT IF(p_entidad = 'requerimiento_metrologia',
                  GREATEST(4999, IFNULL(MAX(IF(CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED) >= 5000,
                                               CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED), NULL)), 0)) + 1,
                  IFNULL(MAX(IF(CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED) < 5000,
                                CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED), NULL)), 0) + 1)
        INTO   v_n
        FROM   requerimiento
        WHERE  numero REGEXP '^RQ-[0-9]+-[0-9]{4}$';
        SET v_codigo = CONCAT('RQ-', LPAD(v_n, 4, '0'), '-', YEAR(NOW()));
    ELSEIF p_entidad = 'propuesta' THEN
        SELECT IFNULL(MAX(id_propuesta), 0) + 1 INTO v_n FROM propuesta_comercial;
        -- Mismo formato que propuesta_comercial.numero (migración 95): PC-<correlativo>-<versión 1>-<año>
        SET v_codigo = CONCAT('PC-', IF(CHAR_LENGTH(CAST(v_n AS CHAR)) >= 4, CAST(v_n AS CHAR), LPAD(v_n, 4, '0')), '-1-', YEAR(NOW()));
    ELSEIF p_entidad = 'suministro' THEN
        SELECT IFNULL(MAX(id_suministro), 0) + 1 INTO v_n FROM suministros;
        SET v_codigo = CONCAT('SUM-', LPAD(v_n, 4, '0'));
    ELSEIF p_entidad = 'equipo_cliente' THEN
        SELECT IFNULL(MAX(CAST(SUBSTRING_INDEX(codigo_tw, '-', -1) AS UNSIGNED)), 0) + 1 INTO v_n
        FROM equipo_cliente
        WHERE codigo_tw LIKE CONCAT('EQ-TW-', YEAR(NOW()), '-%');
        SET v_codigo = CONCAT('EQ-TW-', YEAR(NOW()), '-', LPAD(v_n, 4, '0'));
    END IF;

    IF v_codigo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Entidad no válida. Use requerimiento, propuesta, suministro o equipo_cliente.' AS Mensaje;
    ELSE
        SELECT 2 AS IdTipoMensaje, 'Código referencial: el definitivo se asigna al guardar.' AS Mensaje;
        SELECT p_entidad AS entidad, v_codigo AS codigo;
    END IF;
END$$

DELIMITER ;
