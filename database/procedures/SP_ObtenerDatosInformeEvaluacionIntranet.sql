-- ============================================================
-- SP_ObtenerDatosInformeEvaluacionIntranet  (M18 — PDF del Informe de Evaluación de un equipo desde la INTRANET · solo lectura)
-- Mismo contenido que SP_ObtenerDatosInformeEvaluacionMovil, pero el acceso se valida por PERMISO (evaluacion_bandeja o evaluacion_gestionar) y no por ser el
-- técnico de la evaluación: tras validarlo, reutiliza el SP móvil con el técnico responsable (o el apoyo) de la evaluación, así la validación del móvil no se debilita.
-- El informe del equipo debe estar GENERADO (si no, regla 1 con el motivo). Resultados: los mismos 4 del SP móvil.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerDatosInformeEvaluacionIntranet;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDatosInformeEvaluacionIntranet(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
)
proc: BEGIN
    DECLARE v_tecnico BIGINT DEFAULT NULL;
    DECLARE v_existe  TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 AND FN_PermisoAccion(p_id_usuario, 'evaluacion_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las evaluaciones.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 1, COALESCE(e.id_tecnico_responsable, e.id_tecnico_apoyo) INTO v_existe, v_tecnico
    FROM   evaluacion e
    WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL;

    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_tecnico IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo aún no se ha generado.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ObtenerDatosInformeEvaluacionMovil(v_tecnico, p_id_evaluacion, p_id_equipo);
END$$

DELIMITER ;
