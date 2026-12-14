-- ============================================================
-- SP_ObtenerArchivoSctrSsoma  (#4487 M10 SSOMA · Pólizas SCTR · lectura)
-- Ruta del documento de sustento vigente de la póliza. Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 (ruta_archivo, nombre_archivo, tipo_contenido).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerArchivoSctrSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerArchivoSctrSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_sctr    BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las pólizas SCTR.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ssoma_sctr WHERE id_sctr = p_id_sctr) THEN
        SELECT 1 AS IdTipoMensaje, 'Póliza SCTR no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT ruta_archivo, nombre_archivo, tipo_contenido FROM ssoma_sctr WHERE id_sctr = p_id_sctr;
END$$

DELIMITER ;
