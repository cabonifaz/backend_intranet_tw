-- ============================================================
-- SP_ListarHomologacionesSsoma  (M10 SSOMA · HU-67 Homologaciones · lectura)
-- Filtros: p_estado (vigente | por_vencer | vencida), p_id_cliente. estado calculado con FN_EstadoVigenciaSsoma.
-- n_os_activas = OS emitidas o en curso del cliente + servicio (las que cubre la homologación). Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 homologaciones.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarHomologacionesSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarHomologacionesSsoma(
    IN p_id_usuario BIGINT,
    IN p_estado     VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_cliente BIGINT
)
proc: BEGIN
    DECLARE v_estado VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las homologaciones SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_estado = NULLIF(LOWER(TRIM(p_estado)), '');
    IF v_estado IS NOT NULL AND v_estado NOT IN ('vigente', 'por_vencer', 'vencida') THEN
        SELECT 1 AS IdTipoMensaje, 'Estado no válido: use vigente, por_vencer o vencida.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT x.*
    FROM (
        SELECT h.id_homologacion, h.id_cliente, c.razon_social, h.id_tipo_servicio, ts.String1 AS tipo_servicio,
               h.version, h.nombre_archivo, h.tipo_contenido, h.tamano_bytes, h.fecha_emision, h.fecha_vencimiento, h.nota,
               REPLACE(FN_EstadoVigenciaSsoma(h.fecha_vencimiento), 'vencido', 'vencida') AS estado,
               DATEDIFF(h.fecha_vencimiento, CURDATE()) AS dias_para_vencer,
               (SELECT COUNT(*) FROM orden_servicio os
                WHERE os.id_cliente = h.id_cliente AND os.id_tipo_servicio = h.id_tipo_servicio AND os.eliminado_en IS NULL
                  AND os.estado IN ('emitida', 'programada', 'en_ruta', 'en_ejecucion', 'pausada', 'reprogramada', 'bloqueada')) AS n_os_activas,
               NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS actualizado_por,
               IFNULL(h.modificado_en, h.creado_en) AS actualizado_en
        FROM   ssoma_homologacion h
        JOIN   cliente c ON c.id_cliente = h.id_cliente
        LEFT JOIN tabla_maestra ts ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = h.id_tipo_servicio
              AND ts.IdMaestro = (SELECT MAX(t.IdMaestro) FROM tabla_maestra t WHERE t.Descripcion = 'TIPO_SERVICIO' AND t.IdEmpresa = 1)
        LEFT JOIN usuario u ON u.id_usuario = IFNULL(h.modificado_por, h.creado_por)
        WHERE  (IFNULL(p_id_cliente, 0) = 0 OR h.id_cliente = p_id_cliente)
    ) x
    WHERE  v_estado IS NULL OR x.estado = v_estado
    ORDER BY x.fecha_vencimiento, x.razon_social;
END$$

DELIMITER ;
