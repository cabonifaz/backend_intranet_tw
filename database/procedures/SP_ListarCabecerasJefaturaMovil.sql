-- ============================================================
-- SP_ListarCabecerasJefaturaMovil  (App Mobile — Seguimiento de Jefatura: equipos de la OS y si ya tienen cabecera de informe · SOLO LECTURA)
-- Resultados: 1 mensaje · 2 equipos de la OS (los mismos objetivos que ve el técnico).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarCabecerasJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ListarCabecerasJefaturaMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_msg         VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado      VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_salida_utc  DATETIME;
    DECLARE v_llegada_utc DATETIME;
    DECLARE v_hab         TINYINT;
    DECLARE v_motivo      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ValidarServicioJefaturaMovil(p_id_usuario, p_id_os, v_msg);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_ArmarObjetivosMovil(p_id_os, v_estado, v_salida_utc, v_llegada_utc, v_hab, v_motivo);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT t.id_os_equipo, t.numero, t.nombre, t.marca, t.modelo, t.num_serie, t.estado,
           IF(i.id_informe IS NULL, 0, 1) AS tiene_cabecera, i.numero_informe
    FROM   tmp_obj_mov t
    LEFT JOIN informe_tecnico i ON i.id_informe = (SELECT x.id_informe FROM informe_tecnico x
                                                   WHERE x.id_os = p_id_os AND x.id_equipo = t.id_equipo AND x.eliminado_en IS NULL
                                                   ORDER BY x.id_informe DESC LIMIT 1)
    ORDER BY t.numero;
    DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
END$$

DELIMITER ;
