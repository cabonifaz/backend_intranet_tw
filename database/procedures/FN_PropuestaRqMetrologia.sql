-- #4517 (24/12/2026) 1 si el RQ de la propuesta es del área Metrología (catálogo AREA_REQUERIMIENTO 64), 0 si no o no existe.
-- Es el dato de entrada de FN_SuministroEnOrden. La usan FN_TiposOrdenPropuesta, SP_EmitirOrdenesPropuesta, SP_PrepararOrdenServicio,
-- SP_ResumenOrdenesPropuesta y SP_GuardarOrdenServicio.
DROP FUNCTION IF EXISTS FN_PropuestaRqMetrologia;

DELIMITER $$

CREATE FUNCTION FN_PropuestaRqMetrologia(
    p_id_propuesta BIGINT
) RETURNS TINYINT
READS SQL DATA
BEGIN
    DECLARE v_metro TINYINT DEFAULT 0;
    SELECT IFNULL(MAX(IF(IFNULL(a.String1, '') LIKE '%metrolog%', 1, 0)), 0) INTO v_metro
    FROM propuesta_comercial p
    LEFT JOIN requerimiento r ON r.id_requerimiento = p.id_requerimiento
    LEFT JOIN tabla_maestra a ON a.IdMaestro = 64 AND a.IdEmpresa = 1 AND a.Num1 = r.id_area
    WHERE p.id_propuesta = p_id_propuesta;
    RETURN v_metro;
END$$

DELIMITER ;
