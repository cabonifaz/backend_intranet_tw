-- ============================================================
-- SP_ObtenerHistorialCeldaMatrizSsoma  (M10 SSOMA · HU-47 Matriz Cliente × Servicio · lectura)
-- Historial de una celda (agrego / quito / copio), del más reciente al más antiguo. Acción ssoma_catalogo_ver.
-- Resultados: 1 mensaje · 2 historial.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerHistorialCeldaMatrizSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerHistorialCeldaMatrizSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_celda   BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la matriz SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ssoma_celda_matriz WHERE id_celda = p_id_celda) THEN
        SELECT 1 AS IdTipoMensaje, 'Celda no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT h.id_historial, h.accion, h.id_requisito, r.nombre AS requisito, r.tipo AS tipo_requisito, h.detalle,
           h.id_usuario, NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario,
           h.registrado_en AS fecha
    FROM   ssoma_celda_matriz_historial h
    LEFT JOIN ssoma_requisito r ON r.id_requisito = h.id_requisito
    LEFT JOIN usuario u ON u.id_usuario = h.id_usuario
    WHERE  h.id_celda = p_id_celda
    ORDER BY h.registrado_en DESC, h.id_historial DESC;
END$$

DELIMITER ;
