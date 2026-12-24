-- ============================================================
-- SP_ObtenerReprogramacionMovil  (App Mobile — "Reprogramar lo pendiente" de la OS / OM · solo lectura)
-- Para la OS del técnico: ¿puede reprogramar los objetivos que quedaron sin concluir en su visita? y la última solicitud (si hay).
--   disponible = 1 solo si: la OS no está cerrada, su visita (SP_ResolverVisitaReprogramacionMovil; funciona con o sin PROGRAMACION_PARCIAL)
--   tiene equipos elegidos, no está cerrada y le quedan objetivos sin informe generado. Si no, motivo_no_disponible dice por qué.
-- Resultados: 1 mensaje; 2 (numero_os, estado_os, disponible, motivo_no_disponible, objetivos, pendientes, codigos, estado, fecha_propuesta, hora_inicio, hora_fin, motivo, comentario).
--   estado: NULL | pendiente | aprobada | rechazada (la última solicitud de la OS).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerReprogramacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerReprogramacionMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado_os VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_pmsg   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_no     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_prog   BIGINT DEFAULT NULL;
    DECLARE v_obj    INT DEFAULT 0;
    DECLARE v_pend   INT DEFAULT 0;
    DECLARE v_disp   TINYINT DEFAULT 0;
    DECLARE v_codigos VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sol    BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    SELECT os.estado INTO v_estado_os FROM orden_servicio os WHERE os.id_os = p_id_os;

    IF v_estado_os = 'finalizada' THEN
        SET v_no = CONCAT(v_num, ' ya está cerrada.');
    ELSE
        CALL SP_ResolverVisitaReprogramacionMovil(p_id_usuario, p_id_os, v_prog, v_pmsg);
        IF v_prog IS NULL THEN
            SET v_no = IFNULL(v_pmsg, 'No se encontró tu visita de este servicio.');
        ELSEIF EXISTS (SELECT 1 FROM programacion pr WHERE pr.id_programacion = v_prog AND pr.cerrada_en IS NOT NULL) THEN
            SET v_no = 'Esta visita ya está cerrada.';
        ELSE
            CALL SP_ArmarPendientesVisitaMovil(p_id_os, v_prog, v_obj, v_pend);
            IF v_obj = 0 THEN
                SET v_no = 'Esta visita no tiene equipos elegidos en la programación: avisa a Programación.';
            ELSEIF v_pend = 0 THEN
                SET v_no = 'No quedan objetivos pendientes en esta visita.';
            ELSE
                SET v_disp = 1;
                SELECT LEFT(GROUP_CONCAT(t.codigo ORDER BY t.id_os_equipo SEPARATOR ', '), 500) INTO v_codigos FROM tmp_rp_pend t;
            END IF;
            DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
        END IF;
    END IF;

    SELECT MAX(s.id_solicitud) INTO v_sol FROM reprogramacion_os_solicitud s WHERE s.id_os = p_id_os AND s.eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT v_num AS numero_os, v_estado_os AS estado_os, v_disp AS disponible, v_no AS motivo_no_disponible, v_obj AS objetivos, v_pend AS pendientes, v_codigos AS codigos,
           s.estado, s.fecha_propuesta, TIME_FORMAT(s.hora_inicio, '%H:%i') AS hora_inicio, TIME_FORMAT(s.hora_fin, '%H:%i') AS hora_fin, s.motivo, s.comentario
    FROM   (SELECT 1 AS x) u
    LEFT JOIN reprogramacion_os_solicitud s ON s.id_solicitud = v_sol;
END$$

DELIMITER ;
