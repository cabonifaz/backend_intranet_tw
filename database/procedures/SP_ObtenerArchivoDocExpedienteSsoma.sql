-- ============================================================
-- SP_ObtenerArchivoDocExpedienteSsoma  (M10 SSOMA · HU-50 / HU-66 · lectura)
-- Ruta del archivo de un documento del expediente para verlo o descargarlo.
-- p_id_version NULL o 0 → la versión vigente. En 'tecnico' valida que el documento sea de p_id_tecnico. Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 (ruta_archivo, nombre_archivo, tipo_contenido).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerArchivoDocExpedienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerArchivoDocExpedienteSsoma(
    IN p_id_usuario BIGINT,
    IN p_origen     VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_tecnico BIGINT,
    IN p_id_doc     BIGINT,
    IN p_id_version BIGINT
)
proc: BEGIN
    DECLARE v_ruta   VARCHAR(500);
    DECLARE v_nombre VARCHAR(255);
    DECLARE v_tipo   VARCHAR(100);

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los expedientes SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_origen = 'tecnico' THEN
        SELECT MAX(IFNULL(v.ruta_archivo, d.ruta_archivo)), MAX(IFNULL(v.nombre_archivo, d.nombre_archivo)), MAX(IFNULL(v.tipo_contenido, d.tipo_contenido))
        INTO   v_ruta, v_nombre, v_tipo
        FROM   ssoma_doc_tecnico d
        LEFT JOIN ssoma_doc_tecnico_version v ON v.id_doc = d.id_doc AND v.id_version = p_id_version
        WHERE  d.id_doc = p_id_doc AND d.id_tecnico = p_id_tecnico
          AND  (IFNULL(p_id_version, 0) = 0 OR v.id_version IS NOT NULL);
    ELSEIF p_origen = 'tw' THEN
        SELECT MAX(IFNULL(v.ruta_archivo, d.ruta_archivo)), MAX(IFNULL(v.nombre_archivo, d.nombre_archivo)), MAX(IFNULL(v.tipo_contenido, d.tipo_contenido))
        INTO   v_ruta, v_nombre, v_tipo
        FROM   ssoma_doc_tw d
        LEFT JOIN ssoma_doc_tw_version v ON v.id_doc = d.id_doc AND v.id_version = p_id_version
        WHERE  d.id_doc = p_id_doc
          AND  (IFNULL(p_id_version, 0) = 0 OR v.id_version IS NOT NULL);
    END IF;

    IF v_ruta IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Documento no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT v_ruta AS ruta_archivo, v_nombre AS nombre_archivo, v_tipo AS tipo_contenido;
END$$

DELIMITER ;
