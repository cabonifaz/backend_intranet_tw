-- ============================================================
-- SP_ObtenerArchivoDocProyectoSsoma  (M10 SSOMA · HU-49 Ficha OS · lectura)
-- Ruta del archivo de un documento de proyecto de la OS (vigente o histórico). Acción ssoma_os_ver.
-- Resultados: 1 mensaje · 2 (ruta_archivo, nombre_archivo, tipo_contenido).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerArchivoDocProyectoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerArchivoDocProyectoSsoma(
    IN p_id_usuario      BIGINT,
    IN p_id_os           BIGINT,
    IN p_id_doc_proyecto BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la ficha SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ssoma_doc_proyecto_os WHERE id_doc_proyecto = p_id_doc_proyecto AND id_os = p_id_os) THEN
        SELECT 1 AS IdTipoMensaje, 'Documento no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT ruta_archivo, nombre_archivo, tipo_contenido
    FROM   ssoma_doc_proyecto_os WHERE id_doc_proyecto = p_id_doc_proyecto;
END$$

DELIMITER ;
