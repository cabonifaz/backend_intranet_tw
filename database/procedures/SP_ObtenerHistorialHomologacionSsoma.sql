-- ============================================================
-- SP_ObtenerHistorialHomologacionSsoma  (M10 SSOMA · HU-67 Homologaciones · lectura)
-- Versiones de la homologación, de la más reciente a la más antigua. Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 versiones.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerHistorialHomologacionSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerHistorialHomologacionSsoma(
    IN p_id_usuario      BIGINT,
    IN p_id_homologacion BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las homologaciones SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ssoma_homologacion WHERE id_homologacion = p_id_homologacion) THEN
        SELECT 1 AS IdTipoMensaje, 'Homologación no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT v.id_version, v.version, v.nombre_archivo, v.tipo_contenido, v.tamano_bytes, v.fecha_emision, v.fecha_vencimiento,
           v.nota AS motivo, v.subido_por AS id_usuario,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario, v.subido_en
    FROM   ssoma_homologacion_version v
    LEFT JOIN usuario u ON u.id_usuario = v.subido_por
    WHERE  v.id_homologacion = p_id_homologacion
    ORDER BY v.version DESC;
END$$

DELIMITER ;
