-- ============================================================
-- SP_GuardarLecturaInformeFisicoMovil  (App Mobile · lectura con IA del informe a mano)
-- Guarda lo que la IA leyó de las hojas del informe a mano (JSON ya saneado por la API). No toca Variables ni Ensayos: esos valores solo se PROPONEN en la app.
--   Vuelve a validar que la OS sea del técnico, el equipo un objetivo de la OS y que la hoja leída sea la evidencia «informe» de ese equipo. Auditoría en auditoria_evento.
-- Resultados: 1 mensaje · 2 (id_lectura, leido_en = hora de Lima).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarLecturaInformeFisicoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarLecturaInformeFisicoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_id_evidencia BIGINT,
    IN p_hojas        INT,
    IN p_datos        LONGTEXT,
    IN p_motor        VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_id_eq   BIGINT DEFAULT NULL;
    DECLARE v_ok      INT DEFAULT 0;
    DECLARE v_lectura BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 OR IFNULL(p_id_evidencia, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_datos IS NULL OR JSON_VALID(p_datos) = 0 OR CHAR_LENGTH(p_datos) > 60000 THEN
        SELECT 1 AS IdTipoMensaje, 'La lectura del informe no es válida.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT oe.id_equipo INTO v_id_eq
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_id_eq IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_ok FROM evidencia_fotografica f
    WHERE  f.id_evidencia = p_id_evidencia AND f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'informe' AND f.eliminado_en IS NULL;
    IF v_ok = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La foto leída no es el informe a mano de este equipo.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;
    INSERT INTO lectura_informe_fisico_movil (id_os, id_equipo, id_os_equipo, id_evidencia, hojas, datos, motor, creado_en, creado_por)
    VALUES (p_id_os, v_id_eq, p_id_os_equipo, p_id_evidencia, GREATEST(1, LEAST(IFNULL(p_hojas, 1), 4)), p_datos, LEFT(p_motor, 80), UTC_TIMESTAMP(), p_id_usuario);
    SET v_lectura = LAST_INSERT_ID();

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('lectura_informe_fisico_movil', v_lectura, 'leer_informe_fisico', NULL, 'leido',
            'Lectura con IA del informe a mano (variables ambientales y ensayos) para proponer los valores en la app.',
            p_id_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'id_os_equipo', p_id_os_equipo, 'id_evidencia', p_id_evidencia, 'motor', p_motor));
    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Informe leído.' AS Mensaje;
    SELECT v_lectura AS id_lectura, CONVERT_TZ(UTC_TIMESTAMP(), '+00:00', '-05:00') AS leido_en;
END$$

DELIMITER ;
