-- #4517 (corrección 24/12/2026) Regla única de reparto de un suministro de la propuesta entre la OS y la OM, ítem por ítem:
--   · venta (clase equipo, instrumento o pesa) → solo OS, sin mirar flags;
--   · servicio → OM si aplica_metrologia = 1 o si el RQ es de Metrología;
--              → OS si aplica a servicio y a metrología a la vez (mixto: va en las dos),
--                o si el RQ no es de Metrología y el servicio aplica a servicio o no tiene el flag de metrología;
--   · otra clase → ninguna.
-- Ejemplos: RQ de Comercial con un servicio aplica_metrologia = 1 → OM (antes caía en la OS); RQ de Metrología con servicios sin
-- flags → OM, como antes; un mixto → OM y OS, como antes.
-- p_tipo: 'OS' u 'OM'. p_rq_metrologia: FN_PropuestaRqMetrologia de la propuesta. Devuelve 1 si el suministro va en esa orden.
DROP FUNCTION IF EXISTS FN_SuministroEnOrden;

DELIMITER $$

CREATE FUNCTION FN_SuministroEnOrden(
    p_tipo              VARCHAR(2)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    p_clase             VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    p_aplica_servicio   TINYINT,
    p_aplica_metrologia TINYINT,
    p_rq_metrologia     TINYINT
) RETURNS TINYINT
DETERMINISTIC NO SQL
BEGIN
    DECLARE v_serv  TINYINT DEFAULT IF(IFNULL(p_aplica_servicio, 0) = 1, 1, 0);
    DECLARE v_metro TINYINT DEFAULT IF(IFNULL(p_aplica_metrologia, 0) = 1, 1, 0);
    DECLARE v_rq    TINYINT DEFAULT IF(IFNULL(p_rq_metrologia, 0) = 1, 1, 0);

    IF p_clase IN ('equipo', 'instrumento', 'pesa') THEN
        RETURN IF(p_tipo = 'OS', 1, 0);
    END IF;
    IF p_clase = 'servicio' THEN
        IF p_tipo = 'OM' THEN
            RETURN IF(v_metro = 1 OR v_rq = 1, 1, 0);
        END IF;
        IF p_tipo = 'OS' THEN
            RETURN IF((v_serv = 1 AND v_metro = 1) OR (v_rq = 0 AND (v_serv = 1 OR v_metro = 0)), 1, 0);
        END IF;
    END IF;
    RETURN 0;
END$$

DELIMITER ;
