-- ============================================================
-- SP_ObtenerCierreOsMovil  (App Mobile — estado del cierre de una OS / OM con objetivos sin terminar · solo lectura)
-- Para la OS del técnico: cuántos objetivos tiene, cuántos siguen sin informe, cuántos informes están firmados y su última solicitud de cierre (si hay).
-- Cuenta la OS COMPLETA (todas sus visitas): el cierre con aprobación es de toda la orden.
-- Resultados: 1 mensaje; 2 (numero_os, estado_os, objetivos, sin_terminar, firmados, estado, motivo, comentario).  estado: NULL | pendiente | aprobada | rechazada.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCierreOsMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCierreOsMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;
    DECLARE v_sin    INT DEFAULT 0;
    DECLARE v_sol    BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarFirmasOsMovil(p_id_os, NULL, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    SELECT COUNT(*) INTO v_sin FROM tmp_fm_inf WHERE id_informe IS NULL;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    SELECT MAX(s.id_solicitud) INTO v_sol FROM cierre_os_solicitud s WHERE s.id_os = p_id_os AND s.eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_num AS numero_os, os.estado AS estado_os, v_inf AS objetivos, v_sin AS sin_terminar, v_firm AS firmados,
           s.estado AS estado, s.motivo AS motivo, s.comentario AS comentario
    FROM   orden_servicio os
    LEFT JOIN cierre_os_solicitud s ON s.id_solicitud = v_sol
    WHERE  os.id_os = p_id_os;
END$$

DELIMITER ;
