-- ============================================================
-- SP_GuardarHomologacionSsoma  (M10 SSOMA · HU-67 Homologaciones · escritura)
-- p_id_homologacion = 0 → registra (POST /homologaciones) para p_id_cliente + p_id_tipo_servicio.
-- p_id_homologacion > 0 → renueva (POST /homologaciones/{id}/renovar): versión nueva con documento nuevo obligatorio.
-- p_solo_validar = 1 → solo valida (la API lo llama antes de guardar el archivo).
-- Reglas: cliente y tipo de servicio existentes; fechas de emisión (no futura) y vencimiento (posterior a la emisión) obligatorias;
--         [409] ya existe una homologación para ese cliente + servicio (debe renovarse). Nota hasta 1000.
-- Acción ssoma_expediente_gestionar. La re-validación de las OS la hará el motor de validación (fase 5).
-- Resultados: 1 mensaje · 2 (id_homologacion, version, id_version, id_cliente, id_tipo_servicio, estado). Con p_solo_validar = 1, solo el mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarHomologacionSsoma;

DELIMITER $$

CREATE PROCEDURE SP_GuardarHomologacionSsoma(
    IN p_id_usuario       BIGINT,
    IN p_id_homologacion  BIGINT,
    IN p_id_cliente       BIGINT,
    IN p_id_tipo_servicio BIGINT,
    IN p_ruta             VARCHAR(500)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre_archivo   VARCHAR(255)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_contenido   VARCHAR(100)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tamano_bytes     BIGINT,
    IN p_fecha_emision    DATE,
    IN p_fecha_venc       DATE,
    IN p_nota             VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_solo_validar     TINYINT
)
proc: BEGIN
    DECLARE v_id         BIGINT;
    DECLARE v_version    INT;
    DECLARE v_id_version BIGINT;
    DECLARE v_nota       VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar homologaciones SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_id_homologacion, 0) > 0 THEN
        IF NOT EXISTS (SELECT 1 FROM ssoma_homologacion WHERE id_homologacion = p_id_homologacion) THEN
            SELECT 1 AS IdTipoMensaje, 'Homologación no encontrada.' AS Mensaje; LEAVE proc;
        END IF;
    ELSE
        IF NOT EXISTS (SELECT 1 FROM cliente WHERE id_cliente = p_id_cliente AND eliminado_en IS NULL) THEN
            SELECT 1 AS IdTipoMensaje, 'Cliente no encontrado.' AS Mensaje; LEAVE proc;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'TIPO_SERVICIO' AND IdEmpresa = 1 AND Num1 = p_id_tipo_servicio) THEN
            SELECT 1 AS IdTipoMensaje, 'Tipo de servicio no encontrado.' AS Mensaje; LEAVE proc;
        END IF;
        IF EXISTS (SELECT 1 FROM ssoma_homologacion WHERE id_cliente = p_id_cliente AND id_tipo_servicio = p_id_tipo_servicio) THEN
            SELECT 1 AS IdTipoMensaje, '[409] Ya existe una homologación para ese cliente y servicio: renuévala.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    IF p_fecha_emision IS NULL OR p_fecha_venc IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Indica la fecha de emisión y la de vencimiento.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha_emision > CURDATE() THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha de emisión no puede ser futura.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha_venc <= p_fecha_emision THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha de vencimiento debe ser posterior a la de emisión.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_nota = NULLIF(TRIM(p_nota), '');
    IF CHAR_LENGTH(IFNULL(v_nota, '')) > 1000 THEN
        SELECT 1 AS IdTipoMensaje, 'La nota puede tener hasta 1000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_solo_validar, 0) = 1 THEN
        SELECT 2 AS IdTipoMensaje, 'Validación correcta.' AS Mensaje; LEAVE proc;
    END IF;
    IF NULLIF(TRIM(p_ruta), '') IS NULL OR NULLIF(TRIM(p_nombre_archivo), '') IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Falta el documento.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    IF IFNULL(p_id_homologacion, 0) = 0 THEN
        SET v_version = 1;
        INSERT INTO ssoma_homologacion (id_cliente, id_tipo_servicio, version, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                        fecha_emision, fecha_vencimiento, nota, creado_por)
        VALUES (p_id_cliente, p_id_tipo_servicio, 1, p_ruta, p_nombre_archivo, p_tipo_contenido, IFNULL(p_tamano_bytes, 0),
                p_fecha_emision, p_fecha_venc, v_nota, p_id_usuario);
        SET v_id = LAST_INSERT_ID();
    ELSE
        SET v_id = p_id_homologacion;
        SELECT version + 1 INTO v_version FROM ssoma_homologacion WHERE id_homologacion = v_id FOR UPDATE;
        UPDATE ssoma_homologacion
        SET    version = v_version, ruta_archivo = p_ruta, nombre_archivo = p_nombre_archivo, tipo_contenido = p_tipo_contenido,
               tamano_bytes = IFNULL(p_tamano_bytes, 0), fecha_emision = p_fecha_emision, fecha_vencimiento = p_fecha_venc,
               nota = IFNULL(v_nota, nota), modificado_por = p_id_usuario, modificado_en = NOW()
        WHERE  id_homologacion = v_id;
    END IF;

    INSERT INTO ssoma_homologacion_version (id_homologacion, version, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                            fecha_emision, fecha_vencimiento, nota, subido_por)
    VALUES (v_id, v_version, p_ruta, p_nombre_archivo, p_tipo_contenido, IFNULL(p_tamano_bytes, 0),
            p_fecha_emision, p_fecha_venc, v_nota, p_id_usuario);
    SET v_id_version = LAST_INSERT_ID();

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_version = 1, 'Homologación registrada.', CONCAT('Homologación renovada (versión ', v_version, ').')) AS Mensaje;
    SELECT h.id_homologacion, h.version, v_id_version AS id_version, h.id_cliente, h.id_tipo_servicio,
           REPLACE(FN_EstadoVigenciaSsoma(h.fecha_vencimiento), 'vencido', 'vencida') AS estado
    FROM   ssoma_homologacion h WHERE h.id_homologacion = v_id;
END$$

DELIMITER ;
