-- ============================================================
-- SP_ObtenerHistorialRequisitoSsoma  (M10 SSOMA · HU-46 historial de un requisito · solo lectura)
-- Incluye los requisitos eliminados (para auditoría). Acción ssoma_catalogo_ver.
-- Resultados: 1 mensaje · 2 historial, del más reciente al más antiguo (id_historial, campo, valor_anterior, valor_nuevo, id_usuario, usuario, fecha)
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerHistorialRequisitoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerHistorialRequisitoSsoma(
    IN p_id_usuario   BIGINT,
    IN p_id_requisito BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver el catálogo de requisitos SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ssoma_requisito WHERE id_requisito = p_id_requisito) THEN
        SELECT 1 AS IdTipoMensaje, 'Requisito no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT h.id_historial, h.campo, h.valor_anterior, h.valor_nuevo, h.id_usuario,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario,
           h.registrado_en AS fecha
    FROM ssoma_requisito_historial h
    LEFT JOIN usuario u ON u.id_usuario = h.id_usuario
    WHERE h.id_requisito = p_id_requisito
    ORDER BY h.registrado_en DESC, h.id_historial DESC;
END$$

DELIMITER ;
