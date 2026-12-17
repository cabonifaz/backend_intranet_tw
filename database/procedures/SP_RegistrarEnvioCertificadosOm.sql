-- ============================================================
-- SP_RegistrarEnvioCertificadosOm  (M17 · HU-101 Enviar certificados al cliente · escritura)
-- Ya enviado el correo por la API: marca enviado_al_cliente_en / por, destinatarios e id del correo en Brevo.
-- p_ids: arreglo JSON de id_certificado_om (todos de la OM) · p_enviado_a: correos separados por coma.
-- Acción emision_certificados_gestionar.
-- Resultados: 1 mensaje · 2 certificados enviados (id_certificado_om, id_os_equipo, numero_certificado, enviado_al_cliente_en en hora de Lima).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarEnvioCertificadosOm;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarEnvioCertificadosOm(
    IN p_id_usuario BIGINT,
    IN p_id_om      BIGINT,
    IN p_ids        TEXT,
    IN p_enviado_a  VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_mensaje VARCHAR(200)
)
proc: BEGIN
    DECLARE v_ahora DATETIME;
    DECLARE v_n     INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para enviar certificados al cliente.' AS Mensaje; LEAVE proc;
    END IF;
    IF JSON_VALID(IFNULL(p_ids, '')) = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Datos del envío no válidos.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_ahora = UTC_TIMESTAMP();

    START TRANSACTION;

    UPDATE certificado_om_equipo ce
    JOIN   JSON_TABLE(CAST(p_ids AS JSON), '$[*]' COLUMNS (id BIGINT PATH '$')) j ON j.id = ce.id_certificado_om
    SET    ce.enviado_al_cliente_en  = v_ahora,
           ce.enviado_al_cliente_por = p_id_usuario,
           ce.enviado_a              = LEFT(p_enviado_a, 1000),
           ce.id_mensaje_correo      = p_id_mensaje,
           ce.modificado_por         = p_id_usuario
    WHERE  ce.id_os = p_id_om AND ce.eliminado_en IS NULL;
    SET v_n = ROW_COUNT();

    IF v_n = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ningún certificado de la lista pertenece a la orden.' AS Mensaje; LEAVE proc;
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_om, 'enviar_certificados_om', NULL, NULL,
            CONCAT(v_n, ' certificado(s) enviado(s) al cliente (', LEFT(IFNULL(p_enviado_a, ''), 300), ').'), p_id_usuario, NOW(),
            JSON_OBJECT('idsCertificado', CAST(p_ids AS JSON), 'idMensaje', p_id_mensaje));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT(v_n, IF(v_n = 1, ' certificado enviado', ' certificados enviados'), ' al cliente.') AS Mensaje;
    SELECT ce.id_certificado_om, ce.id_os_equipo, ce.numero_certificado,
           CONVERT_TZ(ce.enviado_al_cliente_en, '+00:00', '-05:00') AS enviado_al_cliente_en
    FROM   certificado_om_equipo ce
    JOIN   JSON_TABLE(CAST(p_ids AS JSON), '$[*]' COLUMNS (id BIGINT PATH '$')) j ON j.id = ce.id_certificado_om
    WHERE  ce.id_os = p_id_om AND ce.eliminado_en IS NULL;
END$$

DELIMITER ;
