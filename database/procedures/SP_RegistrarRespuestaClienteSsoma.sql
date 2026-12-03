-- ============================================================
-- SP_RegistrarRespuestaClienteSsoma  (M10 SSOMA · HU-73 Respuesta del cliente / cancelación · escritura)
-- Cierra el envío activo (esperando) de una OS en enviada_cliente (otro estado → [409]). p_accion:
--   aceptacion  → envío aceptado; OS a aceptada_cliente (evento aceptacion_cliente). Es la condición para pasar a Programación.
--                 p_fecha (opcional, por defecto hoy, no futura), p_texto = nota (opcional).
--   observacion → envío observado; cada documento de p_docs (id_doc_proyecto de la OS) queda observado_cliente = 1 con el comentario;
--                 OS a pendiente_ssoma (evento observacion_cliente) y se re-evalúa. p_fecha obligatoria (no futura);
--                 hay que indicar al menos un documento o un comentario (p_texto).
--   cancelacion → envío cancelado; la OS vuelve al estado previo al envío (evento cancelacion_envio). p_texto = motivo (obligatorio).
-- Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 (id_envio, estado_anterior, estado_ssoma).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarRespuestaClienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarRespuestaClienteSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_accion     VARCHAR(20),
    IN p_fecha      DATE,
    IN p_texto      VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_docs       TEXT
)
proc: BEGIN
    DECLARE v_estado  VARCHAR(30);
    DECLARE v_envio   BIGINT;
    DECLARE v_previo  VARCHAR(30);
    DECLARE v_nuevo   VARCHAR(30);
    DECLARE v_texto   VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_fecha   DATE;
    DECLARE v_json    JSON;
    DECLARE v_n       INT DEFAULT 0;
    DECLARE v_validos INT DEFAULT 0;
    DECLARE v_ant     VARCHAR(30);
    DECLARE v_nue     VARCHAR(30);
    DECLARE v_alerta  TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para registrar la respuesta del cliente.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_accion NOT IN ('aceptacion', 'observacion', 'cancelacion') THEN
        SELECT 1 AS IdTipoMensaje, 'Acción no válida.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_texto = NULLIF(TRIM(p_texto), '');
    SET v_fecha = IFNULL(p_fecha, IF(p_accion = 'aceptacion', CURDATE(), NULL));
    IF CHAR_LENGTH(IFNULL(v_texto, '')) > 1000 THEN
        SELECT 1 AS IdTipoMensaje, 'El texto puede tener hasta 1000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_accion IN ('aceptacion', 'observacion') AND v_fecha IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Indica la fecha de la observación.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_fecha IS NOT NULL AND v_fecha > CURDATE() THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha no puede ser futura.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_accion = 'cancelacion' AND (v_texto IS NULL OR CHAR_LENGTH(v_texto) < 5) THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo de la cancelación (al menos 5 caracteres).' AS Mensaje; LEAVE proc;
    END IF;

    IF p_accion = 'observacion' THEN
        SET p_docs = IFNULL(NULLIF(TRIM(p_docs), ''), '[]');
        IF JSON_VALID(p_docs) = 0 OR JSON_TYPE(CAST(p_docs AS JSON)) <> 'ARRAY' THEN
            SELECT 1 AS IdTipoMensaje, 'La lista de documentos observados no es válida.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_json = CAST(p_docs AS JSON);
        SELECT COUNT(DISTINCT j.id) INTO v_n FROM JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j;
        IF v_n = 0 AND v_texto IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Indica los documentos observados o un comentario.' AS Mensaje; LEAVE proc;
        END IF;
        SELECT COUNT(DISTINCT d.id_doc_proyecto) INTO v_validos
        FROM   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j
        JOIN   ssoma_doc_proyecto_os d ON d.id_doc_proyecto = j.id AND d.id_os = p_id_os AND d.vigente = 1;
        IF v_validos <> v_n THEN
            SELECT 1 AS IdTipoMensaje, 'Algún documento observado no pertenece a la orden o ya fue reemplazado.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    START TRANSACTION;

    SELECT estado_ssoma INTO v_estado FROM ssoma_validacion_os WHERE id_os = p_id_os FOR UPDATE;
    IF v_estado IS NULL OR v_estado <> 'enviada_cliente' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, '[409] La orden no tiene un envío al cliente esperando respuesta.' AS Mensaje; LEAVE proc;
    END IF;
    SELECT MAX(id_envio) INTO v_envio FROM ssoma_envio_cliente WHERE id_os = p_id_os AND estado_respuesta = 'esperando';
    SELECT estado_previo INTO v_previo FROM ssoma_envio_cliente WHERE id_envio = v_envio;

    IF p_accion = 'aceptacion' THEN
        SET v_nuevo = 'aceptada_cliente';
        UPDATE ssoma_envio_cliente
        SET    estado_respuesta = 'aceptado', fecha_respuesta = v_fecha, nota_respuesta = v_texto,
               id_usuario_respuesta = p_id_usuario, respondido_en = NOW()
        WHERE  id_envio = v_envio;
        UPDATE ssoma_validacion_os SET estado_ssoma = v_nuevo, actualizado_en = NOW() WHERE id_os = p_id_os;
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (p_id_os, 'aceptacion_cliente', p_id_usuario,
                JSON_OBJECT('idEnvio', v_envio, 'fechaAceptacion', v_fecha, 'nota', v_texto,
                            'estadoAnterior', 'enviada_cliente', 'estadoNuevo', v_nuevo));

    ELSEIF p_accion = 'observacion' THEN
        SET v_nuevo = 'pendiente_ssoma';
        UPDATE ssoma_doc_proyecto_os d
        JOIN   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j ON j.id = d.id_doc_proyecto
        SET    d.observado_cliente = 1, d.comentario_observacion = v_texto, d.fecha_observacion = v_fecha
        WHERE  d.id_os = p_id_os;
        UPDATE ssoma_envio_cliente
        SET    estado_respuesta = 'observado', fecha_respuesta = v_fecha, nota_respuesta = v_texto,
               id_usuario_respuesta = p_id_usuario, respondido_en = NOW()
        WHERE  id_envio = v_envio;
        INSERT INTO ssoma_observacion_cliente (id_envio, id_os, docs_observados, comentario, fecha_observacion, id_usuario)
        VALUES (v_envio, p_id_os, v_json, v_texto, v_fecha, p_id_usuario);
        UPDATE ssoma_validacion_os SET estado_ssoma = v_nuevo, actualizado_en = NOW() WHERE id_os = p_id_os;
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (p_id_os, 'observacion_cliente', p_id_usuario,
                JSON_OBJECT('idEnvio', v_envio, 'docsObservados', v_json, 'comentario', v_texto, 'fechaObservacion', v_fecha,
                            'estadoAnterior', 'enviada_cliente', 'estadoNuevo', v_nuevo));
        -- Re-evaluación inmediata (puede volver a habilitarse si una homologación cubre el proyecto)
        CALL SP_EvaluarSsomaOsInterno(p_id_os, 'observacion', p_id_usuario, v_ant, v_nue, v_alerta);
        SET v_nuevo = v_nue;

    ELSE
        SET v_nuevo = v_previo;
        UPDATE ssoma_envio_cliente
        SET    estado_respuesta = 'cancelado', motivo_cancelacion = v_texto, id_usuario_respuesta = p_id_usuario, respondido_en = NOW()
        WHERE  id_envio = v_envio;
        UPDATE ssoma_validacion_os SET estado_ssoma = v_nuevo, actualizado_en = NOW() WHERE id_os = p_id_os;
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (p_id_os, 'cancelacion_envio', p_id_usuario,
                JSON_OBJECT('idEnvio', v_envio, 'motivo', v_texto, 'estadoAnterior', 'enviada_cliente', 'estadoNuevo', v_nuevo));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           CASE p_accion WHEN 'aceptacion'  THEN 'Aceptación del cliente registrada. La orden queda lista para programar.'
                         WHEN 'observacion' THEN 'Observación del cliente registrada. Reemplaza los documentos observados.'
                         ELSE 'Envío cancelado.' END AS Mensaje;
    SELECT v_envio AS id_envio, 'enviada_cliente' AS estado_anterior, v_nuevo AS estado_ssoma;
END$$

DELIMITER ;
