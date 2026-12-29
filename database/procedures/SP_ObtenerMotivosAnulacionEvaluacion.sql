-- M18 Evaluaciones (HU-104) Motivos tipificados para anular una evaluación (catálogo MOTIVO_ANULACION_EVALUACION, migración 171).
-- Acceso: evaluacion_gestionar. Resultados: 1 mensaje, 2 motivos.
DROP PROCEDURE IF EXISTS SP_ObtenerMotivosAnulacionEvaluacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerMotivosAnulacionEvaluacion(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para anular evaluaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT t.Num1 AS id_motivo, t.String1 AS nombre, t.String2 AS codigo
    FROM tabla_maestra t
    WHERE t.Descripcion = 'MOTIVO_ANULACION_EVALUACION' AND t.IdEmpresa = 1 AND t.eliminado_en IS NULL
    ORDER BY t.Num1;
END$$

DELIMITER ;
