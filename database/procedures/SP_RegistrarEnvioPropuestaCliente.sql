-- #4513 — Registra el correo de la propuesta al cliente (envío original HU-10b o reenvío), después de que la API lo mandó por Brevo.
--   Guarda PARA, CC, asunto, cuerpo y plantilla (para precargar el siguiente reenvío) y si el correo salió o no.
--   p_tipo: envio | reenvio. El reenvío deja además auditoría (reenvio_cliente) y aparece en el timeline del seguimiento
--   (SP_ObtenerDetalleSeguimiento, tipo correo_reenviado). No cambia el estado de la propuesta.
-- Resultados: 1 mensaje · 2 (id_envio, enviado_en).
DROP PROCEDURE IF EXISTS SP_RegistrarEnvioPropuestaCliente;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarEnvioPropuestaCliente(
    IN p_id_propuesta   BIGINT,
    IN p_tipo           VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_para_json      JSON,
    IN p_cc_json        JSON,
    IN p_asunto         VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_cuerpo_html    MEDIUMTEXT   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_plantilla   INT,
    IN p_correo_enviado TINYINT,
    IN p_correo_error   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_usuario     BIGINT
)
proc: BEGIN
    DECLARE v_numero   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_usuario  VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_destinos VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id       BIGINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF p_tipo NOT IN ('envio', 'reenvio') THEN
        SELECT 1 AS IdTipoMensaje, 'Tipo de envío no válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT numero, estado INTO v_numero, v_estado
    FROM propuesta_comercial WHERE id_propuesta = p_id_propuesta AND eliminado_en IS NULL;
    IF v_numero IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Propuesta no encontrada.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_para_json IS NULL OR JSON_TYPE(p_para_json) <> 'ARRAY' OR JSON_LENGTH(p_para_json) = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Indique al menos un destinatario.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT CONCAT(nombre, ' ', apellido) INTO v_usuario FROM usuario WHERE id_usuario = p_id_usuario;
    SELECT LEFT(GROUP_CONCAT(j.correo ORDER BY j.n SEPARATOR ', '), 1000) INTO v_destinos
    FROM JSON_TABLE(p_para_json, '$[*]' COLUMNS (n FOR ORDINALITY, correo VARCHAR(200) PATH '$.correo')) j;

    START TRANSACTION;

    INSERT INTO propuesta_envio_cliente (id_propuesta, tipo, para_json, cc_json, asunto, cuerpo_html, id_plantilla,
                                         correo_enviado, correo_error, enviado_por, enviado_en, creado_por)
    VALUES (p_id_propuesta, p_tipo, p_para_json,
            IF(p_cc_json IS NULL OR JSON_LENGTH(p_cc_json) = 0, NULL, p_cc_json),
            LEFT(IFNULL(p_asunto, ''), 300), IFNULL(p_cuerpo_html, ''), p_id_plantilla,
            IFNULL(p_correo_enviado, 0), LEFT(p_correo_error, 500), p_id_usuario, NOW(), p_id_usuario);
    SET v_id = LAST_INSERT_ID();

    IF p_tipo = 'reenvio' THEN
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('propuesta', p_id_propuesta, 'reenvio_cliente', v_estado, v_estado,
                CONCAT('Propuesta ', v_numero, ' reenviada al cliente por ', IFNULL(v_usuario, 'el usuario'),
                       IF(IFNULL(p_correo_enviado, 0) = 1, '.', ' (el correo no se pudo enviar).')),
                p_id_usuario, NOW(),
                JSON_OBJECT('id_envio', v_id, 'destinatarios', v_destinos, 'asunto', LEFT(IFNULL(p_asunto, ''), 300),
                            'correo_enviado', IFNULL(p_correo_enviado, 0)));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(p_tipo = 'reenvio', 'Reenvío registrado.', 'Envío registrado.') AS Mensaje;
    SELECT v_id AS id_envio, NOW() AS enviado_en;
END$$

DELIMITER ;
