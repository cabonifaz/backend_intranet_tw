-- ============================================================
-- SP_ObtenerHistorialDocExpedienteSsoma  (M10 SSOMA · HU-50 / HU-66 · lectura)
-- Versiones de un documento del expediente del técnico (p_origen 'tecnico', valida que sea de p_id_tecnico) o de TW ('tw'),
-- de la más reciente a la más antigua. Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 versiones.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerHistorialDocExpedienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerHistorialDocExpedienteSsoma(
    IN p_id_usuario BIGINT,
    IN p_origen     VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_tecnico BIGINT,
    IN p_id_doc     BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los expedientes SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_origen = 'tecnico' THEN
        IF NOT EXISTS (SELECT 1 FROM ssoma_doc_tecnico WHERE id_doc = p_id_doc AND id_tecnico = p_id_tecnico) THEN
            SELECT 1 AS IdTipoMensaje, 'Documento no encontrado.' AS Mensaje; LEAVE proc;
        END IF;
        SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
        SELECT v.id_version, v.version, v.nombre_archivo, v.tipo_contenido, v.tamano_bytes, v.fecha_emision, v.fecha_vencimiento,
               v.motivo, v.subido_por AS id_usuario,
               NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario, v.subido_en
        FROM   ssoma_doc_tecnico_version v
        LEFT JOIN usuario u ON u.id_usuario = v.subido_por
        WHERE  v.id_doc = p_id_doc
        ORDER BY v.version DESC;
    ELSEIF p_origen = 'tw' THEN
        IF NOT EXISTS (SELECT 1 FROM ssoma_doc_tw WHERE id_doc = p_id_doc) THEN
            SELECT 1 AS IdTipoMensaje, 'Documento no encontrado.' AS Mensaje; LEAVE proc;
        END IF;
        SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
        SELECT v.id_version, v.version, v.nombre_archivo, v.tipo_contenido, v.tamano_bytes, v.fecha_emision, v.fecha_vencimiento,
               v.motivo, v.subido_por AS id_usuario,
               NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario, v.subido_en
        FROM   ssoma_doc_tw_version v
        LEFT JOIN usuario u ON u.id_usuario = v.subido_por
        WHERE  v.id_doc = p_id_doc
        ORDER BY v.version DESC;
    ELSE
        SELECT 1 AS IdTipoMensaje, 'Origen no válido.' AS Mensaje;
    END IF;
END$$

DELIMITER ;
