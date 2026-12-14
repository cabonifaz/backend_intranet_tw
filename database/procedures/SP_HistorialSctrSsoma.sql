-- ============================================================
-- SP_HistorialSctrSsoma  (#4487 M10 SSOMA · Pólizas SCTR · lectura)
-- Eventos de la póliza, del más reciente al más antiguo.
-- evento: alta · edicion · documento · tecnico_vinculado · tecnico_desvinculado · anulacion. Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 eventos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_HistorialSctrSsoma;

DELIMITER $$

CREATE PROCEDURE SP_HistorialSctrSsoma(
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

    SELECT h.id_historial, h.evento, h.id_tecnico, h.detalle, h.id_usuario,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario, h.registrado_en
    FROM   ssoma_sctr_historial h
    LEFT JOIN usuario u ON u.id_usuario = h.id_usuario
    WHERE  h.id_sctr = p_id_sctr
    ORDER BY h.registrado_en DESC, h.id_historial DESC;
END$$

DELIMITER ;
