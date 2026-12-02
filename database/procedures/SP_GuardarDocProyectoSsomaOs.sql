-- ============================================================
-- SP_GuardarDocProyectoSsomaOs  (M10 SSOMA · HU-49 Ficha OS · escritura)
-- Sube (o reemplaza) el documento de proyecto de un requisito de tipo proyecto para la OS/OM.
-- El documento anterior del mismo requisito queda vigente = 0 (histórico); si estaba observado por el cliente, el nuevo nace limpio.
-- Reglas: la OS tiene registro SSOMA en pendiente_ssoma, habilitada_ssoma o habilitada_con_excepcion
--         (enviada o aceptada por el cliente → [409]: hay que cancelar el envío primero);
--         el requisito es de tipo proyecto, activo y lo exige la celda de la OS; fecha de emisión no futura;
--         vencimiento posterior a la emisión.
-- p_solo_validar = 1 → solo valida (la API lo llama antes de guardar el archivo).
-- Evento: doc_proyecto_subido (primera vez) o doc_proyecto_reemplazado. La re-validación la dispara el back (SP_RevalidarSsoma 'os').
-- Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 (id_doc_proyecto, reemplazo). Con p_solo_validar = 1, solo el mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarDocProyectoSsomaOs;

DELIMITER $$

CREATE PROCEDURE SP_GuardarDocProyectoSsomaOs(
    IN p_id_usuario     BIGINT,
    IN p_id_os          BIGINT,
    IN p_id_requisito   BIGINT,
    IN p_ruta           VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre_archivo VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_contenido VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tamano_bytes   BIGINT,
    IN p_fecha_emision  DATE,
    IN p_fecha_venc     DATE,
    IN p_solo_validar   TINYINT
)
proc: BEGIN
    DECLARE v_estado   VARCHAR(30);
    DECLARE v_cli      BIGINT;
    DECLARE v_ts       BIGINT;
    DECLARE v_anterior BIGINT;
    DECLARE v_id       BIGINT;
    DECLARE v_nombre   VARCHAR(200);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar la validación SSOMA de las órdenes.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(v.estado_ssoma), MAX(os.id_cliente), MAX(os.id_tipo_servicio) INTO v_estado, v_cli, v_ts
    FROM   ssoma_validacion_os v JOIN orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL
    WHERE  v.id_os = p_id_os;
    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La orden no está en la validación SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_estado IN ('enviada_cliente', 'aceptada_cliente') THEN
        SELECT 1 AS IdTipoMensaje, '[409] La orden ya fue enviada al cliente: cancela el envío antes de cambiar documentos.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(r.nombre) INTO v_nombre
    FROM   ssoma_requisito r
    JOIN   ssoma_celda_matriz_requisito cr ON cr.id_requisito = r.id_requisito
    JOIN   ssoma_celda_matriz m ON m.id_celda = cr.id_celda AND m.id_cliente = v_cli AND m.id_tipo_servicio = v_ts AND m.configurada = 1
    WHERE  r.id_requisito = p_id_requisito AND r.tipo = 'proyecto' AND r.estado = 'activo' AND r.eliminado_en IS NULL;
    IF v_nombre IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El requisito no es un requisito de proyecto que exija la matriz para esta orden.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_fecha_emision IS NOT NULL AND p_fecha_emision > CURDATE() THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha de emisión no puede ser futura.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha_emision IS NOT NULL AND p_fecha_venc IS NOT NULL AND p_fecha_venc <= p_fecha_emision THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha de vencimiento debe ser posterior a la de emisión.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_solo_validar, 0) = 1 THEN
        SELECT 2 AS IdTipoMensaje, 'Validación correcta.' AS Mensaje; LEAVE proc;
    END IF;
    IF NULLIF(TRIM(p_ruta), '') IS NULL OR NULLIF(TRIM(p_nombre_archivo), '') IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Falta el documento.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT MAX(id_doc_proyecto) INTO v_anterior
    FROM   ssoma_doc_proyecto_os WHERE id_os = p_id_os AND id_requisito = p_id_requisito AND vigente = 1 FOR UPDATE;
    UPDATE ssoma_doc_proyecto_os SET vigente = 0 WHERE id_os = p_id_os AND id_requisito = p_id_requisito AND vigente = 1;

    INSERT INTO ssoma_doc_proyecto_os (id_os, id_requisito, vigente, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                       fecha_emision, fecha_vencimiento, subido_por)
    VALUES (p_id_os, p_id_requisito, 1, p_ruta, p_nombre_archivo, p_tipo_contenido, IFNULL(p_tamano_bytes, 0),
            p_fecha_emision, p_fecha_venc, p_id_usuario);
    SET v_id = LAST_INSERT_ID();

    INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
    VALUES (p_id_os, IF(v_anterior IS NULL, 'doc_proyecto_subido', 'doc_proyecto_reemplazado'), p_id_usuario,
            JSON_OBJECT('idRequisito', p_id_requisito, 'requisito', v_nombre, 'idDocProyecto', v_id,
                        'idDocAnterior', v_anterior, 'archivo', p_nombre_archivo));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_anterior IS NULL, 'Documento de proyecto cargado.', 'Documento de proyecto reemplazado.') AS Mensaje;
    SELECT v_id AS id_doc_proyecto, IF(v_anterior IS NULL, 0, 1) AS reemplazo;
END$$

DELIMITER ;
