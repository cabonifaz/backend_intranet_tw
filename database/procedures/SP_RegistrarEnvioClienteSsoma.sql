-- ============================================================
-- SP_RegistrarEnvioClienteSsoma  (M10 SSOMA · HU-73 Envío al cliente · escritura)
-- Registra el envío (ya enviado el correo por la API): la OS pasa a enviada_cliente (evento enviada_cliente).
-- p_destinatarios: [{idContacto, email, nombre}] · p_docs: [idDocProyecto] · p_id_mensaje: id del correo en Brevo.
-- Vuelve a validar el estado (otro estado → [409]). Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 (id_envio, estado_ssoma).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarEnvioClienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarEnvioClienteSsoma(
    IN p_id_usuario    BIGINT,
    IN p_id_os         BIGINT,
    IN p_destinatarios TEXT,
    IN p_docs          TEXT,
    IN p_mensaje       TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_mensaje    VARCHAR(200)
)
proc: BEGIN
    DECLARE v_estado VARCHAR(30);
    DECLARE v_id     BIGINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para enviar documentación SSOMA al cliente.' AS Mensaje; LEAVE proc;
    END IF;
    IF JSON_VALID(IFNULL(p_destinatarios, '')) = 0 OR JSON_VALID(IFNULL(p_docs, '')) = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Datos del envío no válidos.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT estado_ssoma INTO v_estado FROM ssoma_validacion_os WHERE id_os = p_id_os FOR UPDATE;
    IF v_estado IS NULL OR v_estado NOT IN ('habilitada_ssoma', 'habilitada_con_excepcion') THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, '[409] La orden ya no está habilitada para enviarse al cliente.' AS Mensaje; LEAVE proc;
    END IF;

    INSERT INTO ssoma_envio_cliente (id_os, destinatarios, docs_adjuntos, mensaje, estado_previo, id_mensaje_correo, id_usuario)
    VALUES (p_id_os, CAST(p_destinatarios AS JSON), CAST(p_docs AS JSON), NULLIF(TRIM(p_mensaje), ''), v_estado, p_id_mensaje, p_id_usuario);
    SET v_id = LAST_INSERT_ID();

    UPDATE ssoma_validacion_os SET estado_ssoma = 'enviada_cliente', actualizado_en = NOW() WHERE id_os = p_id_os;

    INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
    VALUES (p_id_os, 'enviada_cliente', p_id_usuario,
            JSON_OBJECT('idEnvio', v_id, 'estadoAnterior', v_estado, 'estadoNuevo', 'enviada_cliente',
                        'destinatarios', CAST(p_destinatarios AS JSON), 'docsAdjuntos', CAST(p_docs AS JSON)));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Documentación enviada al cliente.' AS Mensaje;
    SELECT v_id AS id_envio, 'enviada_cliente' AS estado_ssoma;
END$$

DELIMITER ;
