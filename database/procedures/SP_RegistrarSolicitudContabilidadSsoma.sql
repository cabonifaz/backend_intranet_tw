-- ============================================================
-- SP_RegistrarSolicitudContabilidadSsoma  (M10 SSOMA · HU-69 · escritura)
-- Registra la solicitud ya enviada por correo (p_id_solicitud = 0) o marca un reenvío (p_id_solicitud > 0: n_envios + 1).
-- Los técnicos solicitados muestran el documento como «solicitado_contabilidad» en su expediente mientras no se cargue uno nuevo.
-- Si viene una OS, deja el evento solicitud_contabilidad en su línea de tiempo. Acción ssoma_expediente_gestionar.
-- Resultados: 1 mensaje · 2 (id_solicitud, n_envios).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarSolicitudContabilidadSsoma;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarSolicitudContabilidadSsoma(
    IN p_id_usuario     BIGINT,
    IN p_id_solicitud   BIGINT,
    IN p_tecnicos       TEXT,
    IN p_id_requisito   BIGINT,
    IN p_id_os          BIGINT,
    IN p_nota           VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_correo_destino VARCHAR(150),
    IN p_id_mensaje     VARCHAR(200)
)
proc: BEGIN
    DECLARE v_id  BIGINT;
    DECLARE v_os  BIGINT;
    DECLARE v_req BIGINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para solicitar documentos a Contabilidad.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    IF IFNULL(p_id_solicitud, 0) > 0 THEN
        SET v_id = p_id_solicitud;
        UPDATE ssoma_solicitud_contabilidad
        SET    n_envios = n_envios + 1, ultimo_envio_en = NOW(), id_mensaje = p_id_mensaje, correo_destino = p_correo_destino
        WHERE  id_solicitud = v_id;
        SELECT id_os, id_requisito INTO v_os, v_req FROM ssoma_solicitud_contabilidad WHERE id_solicitud = v_id;
    ELSE
        INSERT INTO ssoma_solicitud_contabilidad (id_requisito, id_os, nota, correo_destino, id_mensaje, id_usuario)
        VALUES (p_id_requisito, NULLIF(p_id_os, 0), NULLIF(TRIM(p_nota), ''), p_correo_destino, p_id_mensaje, p_id_usuario);
        SET v_id = LAST_INSERT_ID();
        INSERT IGNORE INTO ssoma_solicitud_contabilidad_tecnico (id_solicitud, id_tecnico)
        SELECT v_id, j.id FROM JSON_TABLE(CAST(p_tecnicos AS JSON), '$[*]' COLUMNS (id BIGINT PATH '$')) j;
        SET v_os = NULLIF(p_id_os, 0);
        SET v_req = p_id_requisito;
    END IF;

    IF v_os IS NOT NULL THEN
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (v_os, 'solicitud_contabilidad', p_id_usuario,
                JSON_OBJECT('idSolicitud', v_id, 'idRequisito', v_req, 'reenvio', IFNULL(p_id_solicitud, 0) > 0,
                            'tecnicos', (SELECT JSON_ARRAYAGG(id_tecnico) FROM ssoma_solicitud_contabilidad_tecnico WHERE id_solicitud = v_id)));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(IFNULL(p_id_solicitud, 0) > 0, 'Solicitud reenviada a Contabilidad.', 'Solicitud enviada a Contabilidad.') AS Mensaje;
    SELECT v_id AS id_solicitud, n_envios FROM ssoma_solicitud_contabilidad WHERE id_solicitud = v_id;
END$$

DELIMITER ;
