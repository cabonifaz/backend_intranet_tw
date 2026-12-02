-- ============================================================
-- SP_ListarDocsTwSsoma  (M10 SSOMA · HU-66 Expediente TW · lectura)
-- Un registro por requisito de tipo empresa activo (y por los inactivos que ya tienen documento).
-- estado: vigente · por_vencer · vencido · no_cargado. n_clientes = clientes que lo exigen en la matriz.
-- Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 documentos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarDocsTwSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarDocsTwSsoma(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los expedientes SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT r.id_requisito, r.nombre AS requisito, r.tiene_vigencia, r.vigencia_meses, r.estado AS estado_requisito,
           d.id_doc, d.version, d.nombre_archivo, d.tipo_contenido, d.tamano_bytes, d.fecha_emision, d.fecha_vencimiento,
           IF(d.id_doc IS NULL, 'no_cargado', FN_EstadoVigenciaSsoma(d.fecha_vencimiento)) AS estado,
           IF(d.fecha_vencimiento IS NULL, NULL, DATEDIFF(d.fecha_vencimiento, CURDATE())) AS dias_para_vencer,
           (SELECT COUNT(DISTINCT m.id_cliente) FROM ssoma_celda_matriz_requisito cr
            JOIN ssoma_celda_matriz m ON m.id_celda = cr.id_celda AND m.configurada = 1
            WHERE cr.id_requisito = r.id_requisito) AS n_clientes,
           NULLIF(TRIM(CONCAT(IFNULL(us.nombre, ''), ' ', IFNULL(us.apellido, ''))), '') AS actualizado_por,
           IFNULL(d.modificado_en, d.creado_en) AS actualizado_en
    FROM   ssoma_requisito r
    LEFT JOIN ssoma_doc_tw d ON d.id_requisito = r.id_requisito
    LEFT JOIN usuario us ON us.id_usuario = IFNULL(d.modificado_por, d.creado_por)
    WHERE  r.tipo = 'empresa' AND r.eliminado_en IS NULL
      AND  (r.estado = 'activo' OR d.id_doc IS NOT NULL)
    ORDER BY FIELD(IF(d.id_doc IS NULL, 'no_cargado', FN_EstadoVigenciaSsoma(d.fecha_vencimiento)),
                   'vencido', 'no_cargado', 'por_vencer', 'vigente'), r.nombre;
END$$

DELIMITER ;
