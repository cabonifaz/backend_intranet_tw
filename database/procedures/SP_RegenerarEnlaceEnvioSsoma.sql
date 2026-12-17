-- ============================================================
-- SP_RegenerarEnlaceEnvioSsoma  (M10 SSOMA · #4488 link de descarga · escritura)
-- Cambia el token del link de un envío y le da 30 días más (el link anterior deja de servir). No es un reenvío:
-- no crea otra ronda ni cambia el estado SSOMA de la OS. Deja el evento enlace_regenerado en la línea de tiempo.
-- La API vuelve a mandar el correo con el link nuevo a los mismos destinatarios.
-- Reglas: el envío es de la OS, es por link y tiene documentos. Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 (id_envio, destinatarios, numero, tipo, razon_social, usuario, correo_usuario, enlace_vence_en en hora de Lima, n_documentos).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegenerarEnlaceEnvioSsoma;

DELIMITER $$

CREATE PROCEDURE SP_RegenerarEnlaceEnvioSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_id_envio   BIGINT,
    IN p_token      VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin
)
proc: BEGIN
    DECLARE v_modo  VARCHAR(20);
    DECLARE v_n     INT DEFAULT 0;
    DECLARE v_vence DATETIME;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar envíos SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_token IS NULL OR p_token NOT REGEXP '^[A-Za-z0-9_-]{43}$' THEN
        SELECT 1 AS IdTipoMensaje, 'Datos no válidos.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(modo_envio), MAX(IFNULL(JSON_LENGTH(docs_enviados), 0)) INTO v_modo, v_n
    FROM   ssoma_envio_cliente WHERE id_envio = p_id_envio AND id_os = p_id_os;
    IF v_modo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Envío no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_modo <> 'enlace' THEN
        SELECT 1 AS IdTipoMensaje, 'Este envío se hizo con adjuntos: no tiene link para regenerar.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_n = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Este envío no tuvo documentos: no tiene link para regenerar.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_vence = UTC_TIMESTAMP() + INTERVAL 30 DAY;

    START TRANSACTION;

    UPDATE ssoma_envio_cliente
    SET    token_enlace = p_token, enlace_vence_en = v_vence, enlace_regenerado_en = NOW()
    WHERE  id_envio = p_id_envio;

    INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
    VALUES (p_id_os, 'enlace_regenerado', p_id_usuario, JSON_OBJECT('idEnvio', p_id_envio));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Link regenerado: vence en 30 días.' AS Mensaje;

    SELECT e.id_envio, CAST(e.destinatarios AS CHAR) AS destinatarios, os.numero, os.tipo, c.razon_social,
           TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS usuario, u.correo AS correo_usuario,
           CONVERT_TZ(v_vence, '+00:00', '-05:00') AS enlace_vence_en, v_n AS n_documentos
    FROM   ssoma_envio_cliente e
    JOIN   orden_servicio os ON os.id_os = e.id_os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN usuario u ON u.id_usuario = p_id_usuario
    WHERE  e.id_envio = p_id_envio;
END$$

DELIMITER ;
