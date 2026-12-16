-- #4483 (reunión con el cliente 14/12/2026) Qué órdenes genera una propuesta aceptada: 'OS', 'OM' o 'OM,OS'.
--   RQ de Comercial (o cualquier área que no sea Metrología) → 1 OS con todos sus suministros.
--   RQ de Metrología → siempre 1 OM con todos sus suministros y, si al menos un suministro de servicio tiene los dos flags
--     (aplica_servicio = 1 y aplica_metrologia = 1), también 1 OS en paralelo solo con esos suministros mixtos.
-- La usan SP_GuardarOrdenServicio, SP_PrepararOrdenServicio, SP_ResumenOrdenesPropuesta, SP_EmitirOrdenesPropuesta,
-- SP_ObtenerTipoOrdenServicio y SP_ObtenerPropuestasDisponiblesOrdenServicio. NULL si la propuesta no existe.
DROP FUNCTION IF EXISTS FN_TiposOrdenPropuesta;

DELIMITER $$

CREATE FUNCTION FN_TiposOrdenPropuesta(
    p_id_propuesta BIGINT
) RETURNS VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
READS SQL DATA
BEGIN
    DECLARE v_existe TINYINT DEFAULT 0;
    DECLARE v_metro  TINYINT DEFAULT 0;

    SELECT COUNT(*), IFNULL(MAX(IF(IFNULL(a.String1, '') LIKE '%metrolog%', 1, 0)), 0) INTO v_existe, v_metro
    FROM propuesta_comercial p
    LEFT JOIN requerimiento r ON r.id_requerimiento = p.id_requerimiento
    LEFT JOIN tabla_maestra a ON a.IdMaestro = 64 AND a.IdEmpresa = 1 AND a.Num1 = r.id_area
    WHERE p.id_propuesta = p_id_propuesta;

    IF v_existe = 0 THEN RETURN NULL; END IF;
    IF v_metro = 0 THEN RETURN 'OS'; END IF;

    IF EXISTS (SELECT 1 FROM propuesta_item i
               JOIN suministros s ON s.id_suministro = i.id_catalogo_item AND s.clase = 'servicio'
                                 AND s.aplica_servicio = 1 AND s.aplica_metrologia = 1
               WHERE i.id_propuesta = p_id_propuesta AND i.eliminado_en IS NULL AND IFNULL(i.es_espaciado, 0) = 0) THEN
        RETURN 'OM,OS';
    END IF;
    RETURN 'OM';
END$$

DELIMITER ;
