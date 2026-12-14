-- ============================================================
-- SP_ObtenerCabeceraInformeJefaturaMovil  (App Mobile — descarga de la cabecera del informe desde el Seguimiento de Jefatura · SOLO LECTURA)
-- Valida el alcance del jefe y entrega la misma cabecera que ve el técnico (SP_ObtenerCabeceraInformeMovil, p_previo = 2), a nombre de quien creó el informe.
-- Si el equipo todavía no tiene informe, va a nombre del técnico principal de la OS y con id_informe NULL: el back arma la hoja en blanco para llenar a mano.
-- Resultados: 1 mensaje; con éxito, los mismos 9 que SP_ObtenerCabeceraInformeMovil.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCabeceraInformeJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCabeceraInformeJefaturaMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_msg     VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ValidarServicioJefaturaMovil(p_id_usuario, p_id_os, v_msg);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SET v_tecnico = (SELECT it.creado_por
                     FROM   os_equipo oe
                     JOIN   informe_tecnico it ON it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.eliminado_en IS NULL
                     WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
                     ORDER BY it.id_informe DESC LIMIT 1);
    IF v_tecnico IS NULL THEN
        SET v_tecnico = (SELECT os.id_tecnico_principal FROM orden_servicio os WHERE os.id_os = p_id_os);
    END IF;
    IF v_tecnico IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El servicio todavía no tiene un técnico asignado.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ObtenerCabeceraInformeMovil(v_tecnico, p_id_os, p_id_os_equipo, 2);
END$$

DELIMITER ;
