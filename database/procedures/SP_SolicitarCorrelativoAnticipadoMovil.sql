-- ============================================================
-- SP_SolicitarCorrelativoAnticipadoMovil  (App Mobile · Servicio Programado — "Pedir correlativo anticipado")
-- El técnico, EN RUTA a la planta, elige un objetivo (equipo) de su OS y pide su correlativo a Metrología. Crea el ticket TK-MET-##### con anticipado = 1.
--   Reglas: la OS es suya; ya marcó la salida (SALIDA_BASE) y la OS está en ruta, en ejecución o pausada (NO exige llegada ni ensayos);
--   el equipo es un objetivo de la OS, no está completado ni bloqueado, aún no tiene certificado y no tiene otro ticket abierto (solicitado o asignado).
--   Tipo de certificado del catálogo TIPO_CERTIFICADO_MET; observación opcional de hasta 300 caracteres.
--   Se serializa por equipo bloqueando su fila de os_equipo. Avisos (canal 5) a los jefes de Metrología y confirmación al técnico. Auditoría en auditoria_evento.
--   Usar el correlativo en el informe sigue exigiendo ensayos finalizados (SP_GuardarCertificadoMovil).
-- Resultados: 1 mensaje (1 regla · 2 éxito · 3 error) · 2 (solo éxito) id_ticket, numero, estado, solicitado_en (hora de Lima), notificados.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_SolicitarCorrelativoAnticipadoMovil;

DELIMITER $$

CREATE PROCEDURE SP_SolicitarCorrelativoAnticipadoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_id_tipo      INT,
    IN p_observacion  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_otro    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_salida   DATETIME;
    DECLARE v_llegada  DATETIME;
    DECLARE v_hab      TINYINT DEFAULT 0;
    DECLARE v_mot      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_eq    BIGINT DEFAULT NULL;
    DECLARE v_est_eq   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_bloq     TINYINT DEFAULT 0;
    DECLARE v_cod_eq   VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cert     VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_obs      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo     VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo_cod VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_dup_num  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_lock     BIGINT DEFAULT NULL;
    DECLARE v_ticket   BIGINT DEFAULT NULL;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre   VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora    DATETIME;
    DECLARE v_jefes    INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        DROP TEMPORARY TABLE IF EXISTS tmp_jm_jefes;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;
    SELECT m.String1, m.String2 INTO v_tipo, v_tipo_cod
    FROM   tabla_maestra m
    WHERE  m.Descripcion = 'TIPO_CERTIFICADO_MET' AND m.IdEmpresa = 1 AND m.Num1 = p_id_tipo AND m.eliminado_en IS NULL LIMIT 1;
    IF IFNULL(p_id_tipo, 0) <= 0 OR v_tipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Elige el tipo de certificado.' AS Mensaje; LEAVE proc;
    END IF;
    -- "Otro": el técnico escribe el tipo; ese texto es el que se guarda, se avisa y se muestra
    IF v_tipo_cod = 'otro' THEN
        SET v_otro = NULLIF(TRIM(IFNULL(p_tipo_otro, '')), '');
        IF v_otro IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Escribe qué tipo de certificado es.' AS Mensaje; LEAVE proc;
        END IF;
        IF CHAR_LENGTH(v_otro) > 100 THEN
            SELECT 1 AS IdTipoMensaje, 'El tipo de certificado puede tener hasta 100 caracteres.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_tipo = v_otro;
    END IF;
    SET v_obs = NULLIF(TRIM(IFNULL(p_observacion, '')), '');
    IF CHAR_LENGTH(v_obs) > 300 THEN
        SELECT 1 AS IdTipoMensaje, 'La observación puede tener hasta 300 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.estado, os.numero INTO v_estado, v_num_os
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_estado IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    -- Serializa por equipo: la fila del objetivo en os_equipo (debe ser de esta OS)
    SELECT oe.id INTO v_lock FROM os_equipo oe
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL FOR UPDATE;

    CALL SP_ArmarObjetivosMovil(p_id_os, v_estado, v_salida, v_llegada, v_hab, v_mot);
    SELECT t.id_equipo, t.estado, IFNULL(t.bloqueado, 0), COALESCE(t.codigo_cliente, t.codigo_tw)
    INTO   v_id_eq, v_est_eq, v_bloq, v_cod_eq
    FROM   tmp_obj_mov t WHERE t.id_os_equipo = p_id_os_equipo;
    DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;

    IF v_estado IN ('programada', 'reprogramada') OR (v_estado = 'en_ruta' AND v_salida IS NULL) THEN
        SET v_msg = 'Podrás pedirlo al iniciar el traslado a la planta.';
    ELSEIF v_estado NOT IN ('en_ruta', 'en_ejecucion', 'pausada') THEN
        SET v_msg = 'El servicio ya no está en curso.';
    ELSEIF v_lock IS NULL OR v_id_eq IS NULL THEN
        SET v_msg = 'El equipo no forma parte de los objetivos de este servicio.';
    ELSEIF v_est_eq = 'completado' THEN
        SET v_msg = 'Este equipo ya está completado.';
    ELSEIF v_bloq = 1 THEN
        SET v_msg = 'Este equipo está bloqueado: no se puede pedir su correlativo.';
    END IF;
    IF v_msg IS NULL THEN
        SELECT it.numero_certificado INTO v_cert
        FROM   informe_tecnico it
        WHERE  it.id_os = p_id_os AND it.id_equipo = v_id_eq AND it.eliminado_en IS NULL
        ORDER BY it.id_informe DESC LIMIT 1;
        IF v_cert IS NOT NULL THEN
            SET v_msg = CONCAT('Este equipo ya tiene el certificado ', v_cert, '.');
        END IF;
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT t.numero INTO v_dup_num
    FROM   ticket_metrologia t
    WHERE  t.id_os = p_id_os AND t.id_equipo = v_id_eq AND t.estado IN ('solicitado', 'asignado') AND t.eliminado_en IS NULL
    ORDER BY t.id_ticket_met DESC LIMIT 1 FOR UPDATE;
    IF v_dup_num IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Ya hay un ticket abierto para este equipo (', v_dup_num, ').') AS Mensaje; LEAVE proc;
    END IF;

    SET v_ahora = UTC_TIMESTAMP();
    INSERT INTO ticket_metrologia (numero, id_os, id_equipo, id_tecnico_solicitante, id_tipo_certificado, tipo_certificado_otro, estado, notas, fecha_solicitud, anticipado, creado_por)
    VALUES (CONCAT('TMP-', FLOOR(RAND() * 1000000000)), p_id_os, v_id_eq, p_id_usuario, p_id_tipo, v_otro, 'solicitado', v_obs, v_ahora, 1, p_id_usuario);
    SET v_ticket = LAST_INSERT_ID();
    SET v_numero = CONCAT('TK-MET-', LPAD(v_ticket, 5, '0'));
    UPDATE ticket_metrologia SET numero = v_numero WHERE id_ticket_met = v_ticket;

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre FROM usuario u WHERE u.id_usuario = p_id_usuario LIMIT 1;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('ticket_metrologia', v_ticket, 'solicitar_correlativo_anticipado', NULL, 'solicitado',
            LEFT(CONCAT(v_nombre, ' pidió en ruta el correlativo anticipado del equipo ', IFNULL(v_cod_eq, ''), ' (', v_num_os, '). Tipo: ', v_tipo, '.'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('ticket', v_numero, 'id_os', p_id_os, 'id_os_equipo', p_id_os_equipo, 'id_equipo', v_id_eq,
                        'id_tipo_certificado', p_id_tipo, 'observacion', v_obs, 'anticipado', 1, 'estado_os', v_estado));

    CALL SP_ArmarJefesMetrologiaMovil();
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT j.id_usuario, 5, 'Solicitud de correlativo anticipado',
           LEFT(CONCAT(v_nombre, ' solicita un correlativo (anticipado · en ruta) · ', v_numero, ' · ', v_num_os, ' · ', IFNULL(v_cod_eq, ''), ' · ', v_tipo), 500),
           'ticket_metrologia', v_ticket, NOW(), p_id_usuario
    FROM   tmp_jm_jefes j WHERE j.id_usuario <> p_id_usuario;
    SET v_jefes = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_jm_jefes;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (p_id_usuario, 5, 'Correlativo anticipado solicitado',
            CONCAT(v_numero, IF(v_jefes > 0, ' · avisado al supervisor de Metrología', ' · en espera de Metrología')),
            'ticket_metrologia', v_ticket, NOW(), p_id_usuario);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Correlativo anticipado solicitado · ticket ', v_numero, ' creado.') AS Mensaje;
    SELECT v_ticket AS id_ticket, v_numero AS numero, 'solicitado' AS estado, CONVERT_TZ(v_ahora, '+00:00', '-05:00') AS solicitado_en, v_jefes AS notificados;
END$$

DELIMITER ;
