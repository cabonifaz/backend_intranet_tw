-- ============================================================
-- SP_RegistrarEnvioClienteSsoma  (M10 SSOMA · HU-73 Envío al cliente · escritura)
-- Registra el envío (ya enviado el correo por la API): la OS pasa a enviada_cliente (evento enviada_cliente).
-- p_destinatarios: [{idContacto, email, nombre}] · p_docs: [idDocProyecto] (los del bloque proyecto, para las observaciones)
-- p_id_mensaje: id del correo en Brevo.
-- #4488 (14/12/2026): el correo lleva un link de descarga. p_docs_enviados: [{tipo, id, requisito, tecnico, nombre, ruta, tamano}]
--   con lo que viaja en el ZIP · p_token: token del link (NULL si no hubo documentos). El link vence a los 30 días.
-- Vuelve a validar el estado (otro estado → [409]). Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 (id_envio, estado_ssoma, enlace_vence_en en hora de Lima).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarEnvioClienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarEnvioClienteSsoma(
    IN p_id_usuario    BIGINT,
    IN p_id_os         BIGINT,
    IN p_destinatarios TEXT,
    IN p_docs          TEXT,
    IN p_mensaje       TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_mensaje    VARCHAR(200),
    IN p_docs_enviados MEDIUMTEXT,
    IN p_token         VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin
)
proc: BEGIN
    DECLARE v_estado VARCHAR(30);
    DECLARE v_id     BIGINT;
    DECLARE v_vence  DATETIME DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para enviar documentación SSOMA al cliente.' AS Mensaje; LEAVE proc;
    END IF;
    IF JSON_VALID(IFNULL(p_destinatarios, '')) = 0 OR JSON_VALID(IFNULL(p_docs, '')) = 0
       OR JSON_VALID(IFNULL(NULLIF(TRIM(p_docs_enviados), ''), '[]')) = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Datos del envío no válidos.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_token IS NOT NULL AND p_token NOT REGEXP '^[A-Za-z0-9_-]{43}$' THEN
        SELECT 1 AS IdTipoMensaje, 'Datos del envío no válidos.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_token IS NOT NULL THEN
        SET v_vence = UTC_TIMESTAMP() + INTERVAL 30 DAY;
    END IF;

    START TRANSACTION;

    SELECT estado_ssoma INTO v_estado FROM ssoma_validacion_os WHERE id_os = p_id_os FOR UPDATE;
    IF v_estado IS NULL OR v_estado NOT IN ('habilitada_ssoma', 'habilitada_con_excepcion') THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, '[409] La orden ya no está habilitada para enviarse al cliente.' AS Mensaje; LEAVE proc;
    END IF;

    INSERT INTO ssoma_envio_cliente (id_os, destinatarios, docs_adjuntos, modo_envio, docs_enviados, token_enlace, enlace_vence_en,
                                     mensaje, estado_previo, id_mensaje_correo, id_usuario)
    VALUES (p_id_os, CAST(p_destinatarios AS JSON), CAST(p_docs AS JSON), 'enlace',
            CAST(IFNULL(NULLIF(TRIM(p_docs_enviados), ''), '[]') AS JSON), p_token, v_vence,
            NULLIF(TRIM(p_mensaje), ''), v_estado, p_id_mensaje, p_id_usuario);
    SET v_id = LAST_INSERT_ID();

    UPDATE ssoma_validacion_os SET estado_ssoma = 'enviada_cliente', actualizado_en = NOW() WHERE id_os = p_id_os;

    INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
    VALUES (p_id_os, 'enviada_cliente', p_id_usuario,
            JSON_OBJECT('idEnvio', v_id, 'estadoAnterior', v_estado, 'estadoNuevo', 'enviada_cliente',
                        'destinatarios', CAST(p_destinatarios AS JSON), 'docsAdjuntos', CAST(p_docs AS JSON),
                        'modo', 'enlace', 'nDocumentos', JSON_LENGTH(CAST(IFNULL(NULLIF(TRIM(p_docs_enviados), ''), '[]') AS JSON))));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Documentación enviada al cliente.' AS Mensaje;
    SELECT v_id AS id_envio, 'enviada_cliente' AS estado_ssoma, CONVERT_TZ(v_vence, '+00:00', '-05:00') AS enlace_vence_en;
END$$

DELIMITER ;
