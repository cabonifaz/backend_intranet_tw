-- ============================================================
-- SP_ObtenerArchivoHomologacionSsoma  (M10 SSOMA · HU-67 Homologaciones · lectura)
-- Ruta del archivo (versión vigente si p_id_version es NULL o 0). Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 (ruta_archivo, nombre_archivo, tipo_contenido).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerArchivoHomologacionSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerArchivoHomologacionSsoma(
    IN p_id_usuario      BIGINT,
    IN p_id_homologacion BIGINT,
    IN p_id_version      BIGINT
)
proc: BEGIN
    DECLARE v_ruta   VARCHAR(500);
    DECLARE v_nombre VARCHAR(255);
    DECLARE v_tipo   VARCHAR(100);

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las homologaciones SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(IFNULL(v.ruta_archivo, h.ruta_archivo)), MAX(IFNULL(v.nombre_archivo, h.nombre_archivo)), MAX(IFNULL(v.tipo_contenido, h.tipo_contenido))
    INTO   v_ruta, v_nombre, v_tipo
    FROM   ssoma_homologacion h
    LEFT JOIN ssoma_homologacion_version v ON v.id_homologacion = h.id_homologacion AND v.id_version = p_id_version
    WHERE  h.id_homologacion = p_id_homologacion
      AND  (IFNULL(p_id_version, 0) = 0 OR v.id_version IS NOT NULL);

    IF v_ruta IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Homologación no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT v_ruta AS ruta_archivo, v_nombre AS nombre_archivo, v_tipo AS tipo_contenido;
END$$

DELIMITER ;
