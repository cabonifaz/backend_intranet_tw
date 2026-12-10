-- ============================================================
-- SP_GuardarDictamenIaAceptacion  (#4480 · Seguimiento Comercial · escritura · uso interno de la API)
-- Guarda el dictamen de la IA sobre la evidencia de una aceptación recién registrada (migración 139). Solo un seguimiento
-- cerrado por aceptación y registrado por el mismo usuario. No cambia el estado de nada: es auditoría.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarDictamenIaAceptacion;

DELIMITER $$

CREATE PROCEDURE SP_GuardarDictamenIaAceptacion(
    IN p_id_usuario     BIGINT,
    IN p_id_seguimiento BIGINT,
    IN p_dictamen       JSON
)
proc: BEGIN
    IF p_dictamen IS NULL OR JSON_VALID(p_dictamen) = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Dictamen no válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM seguimiento_comercial
                   WHERE id_seguimiento = p_id_seguimiento AND estado = 'cerrado_aceptacion' AND creado_por = p_id_usuario) THEN
        SELECT 1 AS IdTipoMensaje, 'Aceptación no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    UPDATE seguimiento_comercial SET dictamen_ia = p_dictamen WHERE id_seguimiento = p_id_seguimiento;
    SELECT 2 AS IdTipoMensaje, 'Dictamen guardado.' AS Mensaje;
END$$

DELIMITER ;
