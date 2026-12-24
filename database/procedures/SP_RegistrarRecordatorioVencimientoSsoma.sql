-- ============================================================
-- SP_RegistrarRecordatorioVencimientoSsoma  (M10 SSOMA · #4512 fase C · recordatorio de vencimiento al cliente · USO DEL SISTEMA)
-- La API ya intentó el correo de un envío: marca sus documentos (p_ids: [id_recordatorio]) como enviados o fallidos (suma un intento;
-- con 3 intentos fallidos ya no se reintenta) y, si salió, deja el evento recordatorio_vencimiento_cliente en la línea de tiempo SSOMA.
-- Solo toca recordatorios pendientes o fallidos de ese envío.
-- Resultados: 1 mensaje · 2 (n_actualizados).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarRecordatorioVencimientoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarRecordatorioVencimientoSsoma(
    IN p_id_envio   BIGINT,
    IN p_ids        TEXT,
    IN p_enviado    TINYINT,
    IN p_id_mensaje VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_error      VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_n     INT DEFAULT 0;
    DECLARE v_id_os BIGINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_envio, 0) <= 0 OR JSON_VALID(IFNULL(p_ids, '')) = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Datos del recordatorio no válidos.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(id_os) INTO v_id_os FROM ssoma_envio_cliente WHERE id_envio = p_id_envio;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Envío no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    UPDATE ssoma_recordatorio_cliente r
    JOIN   JSON_TABLE(CAST(p_ids AS JSON), '$[*]' COLUMNS (id BIGINT PATH '$' NULL ON ERROR)) j ON j.id = r.id_recordatorio
    SET    r.estado            = IF(IFNULL(p_enviado, 0) = 1, 'enviado', 'fallido'),
           r.intentos          = r.intentos + 1,
           r.id_mensaje_correo = IF(IFNULL(p_enviado, 0) = 1, NULLIF(TRIM(p_id_mensaje), ''), r.id_mensaje_correo),
           r.error             = IF(IFNULL(p_enviado, 0) = 1, NULL, LEFT(NULLIF(TRIM(p_error), ''), 500)),
           r.enviado_en        = IF(IFNULL(p_enviado, 0) = 1, NOW(), r.enviado_en)
    WHERE  r.id_envio = p_id_envio AND r.estado IN ('pendiente', 'fallido');
    SET v_n = ROW_COUNT();

    IF IFNULL(p_enviado, 0) = 1 AND v_n > 0 THEN
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (v_id_os, 'recordatorio_vencimiento_cliente', NULL,
                JSON_OBJECT('idEnvio', p_id_envio, 'nDocumentos', v_n, 'idMensaje', NULLIF(TRIM(p_id_mensaje), '')));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Recordatorio registrado.' AS Mensaje;
    SELECT v_n AS n_actualizados;
END$$

DELIMITER ;
