-- #4483 (reunión con el cliente 14/12/2026) Qué órdenes genera una propuesta aceptada: 'OS', 'OM' o 'OM,OS'.
-- #4517 (corrección 24/12/2026): el reparto es ítem por ítem con FN_SuministroEnOrden (venta → OS; servicio con aplica_metrologia
--   o de un RQ de Metrología → OM; mixto → las dos; el resto de servicios de un RQ que no es de Metrología → OS). Hay OM si algún
--   ítem va en la OM y OS si alguno va en la OS. Sin ítems que repartir: OM si el RQ es de Metrología, OS si no (como antes).
-- La usan SP_GuardarOrdenServicio, SP_PrepararOrdenServicio, SP_ResumenOrdenesPropuesta, SP_EmitirOrdenesPropuesta,
-- SP_ObtenerTipoOrdenServicio y SP_ObtenerPropuestasDisponiblesOrdenServicio. NULL si la propuesta no existe.
DROP FUNCTION IF EXISTS FN_TiposOrdenPropuesta;

DELIMITER $$

CREATE FUNCTION FN_TiposOrdenPropuesta(
    p_id_propuesta BIGINT
) RETURNS VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
READS SQL DATA
BEGIN
    DECLARE v_rq TINYINT DEFAULT 0;
    DECLARE v_om TINYINT DEFAULT 0;
    DECLARE v_os TINYINT DEFAULT 0;

    IF NOT EXISTS (SELECT 1 FROM propuesta_comercial WHERE id_propuesta = p_id_propuesta) THEN RETURN NULL; END IF;
    SET v_rq = FN_PropuestaRqMetrologia(p_id_propuesta);

    SELECT IFNULL(MAX(FN_SuministroEnOrden('OM', s.clase, s.aplica_servicio, s.aplica_metrologia, v_rq)), 0),
           IFNULL(MAX(FN_SuministroEnOrden('OS', s.clase, s.aplica_servicio, s.aplica_metrologia, v_rq)), 0)
      INTO v_om, v_os
    FROM propuesta_item i
    JOIN suministros s ON s.id_suministro = i.id_catalogo_item
    WHERE i.id_propuesta = p_id_propuesta AND i.eliminado_en IS NULL AND IFNULL(i.es_espaciado, 0) = 0;

    IF v_om = 1 AND v_os = 1 THEN RETURN 'OM,OS'; END IF;
    IF v_om = 1 THEN RETURN 'OM'; END IF;
    IF v_os = 1 THEN RETURN 'OS'; END IF;
    RETURN IF(v_rq = 1, 'OM', 'OS');
END$$

DELIMITER ;
