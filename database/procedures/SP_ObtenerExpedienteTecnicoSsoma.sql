-- ============================================================
-- SP_ObtenerExpedienteTecnicoSsoma  (M10 SSOMA · HU-50 Expediente del Técnico · lectura)
-- Perfil del técnico + un registro por requisito de tipo personal activo (y por los inactivos de los que ya tiene documento).
-- Las 2 pestañas del front salen de area_responsable (ssoma | contabilidad).
-- estado: vigente · por_vencer · vencido · faltante · solicitado_contabilidad (faltante o vencido con una solicitud a Contabilidad
-- posterior a la última carga). Acción ssoma_expediente_ver.
-- Los clientes para los que está habilitado salen de SP_ListarClientesHabilitadosTecnicoSsoma.
-- Resultados: 1 mensaje · 2 perfil · 3 documentos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerExpedienteTecnicoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerExpedienteTecnicoSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_tecnico BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los expedientes SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_tecnico AND eliminado_en IS NULL
                     AND area IN ('servicio_tecnico', 'metrologia')) THEN
        SELECT 1 AS IdTipoMensaje, 'Técnico no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT u.id_usuario AS id_tecnico, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS nombre, u.numero_documento, u.correo,
           u.area, COALESCE(c.String1, u.cargo) AS cargo, u.estado
    FROM   usuario u
    LEFT JOIN tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
    WHERE  u.id_usuario = p_id_tecnico;

    SELECT r.id_requisito, r.nombre AS requisito, r.area_responsable, r.tiene_vigencia, r.vigencia_meses, r.estado AS estado_requisito,
           d.id_doc, d.version, d.nombre_archivo, d.tipo_contenido, d.tamano_bytes, d.fecha_emision, d.fecha_vencimiento,
           CASE WHEN (d.id_doc IS NULL OR d.fecha_vencimiento < CURDATE()) AND sc.solicitado_en IS NOT NULL
                     AND sc.solicitado_en > IFNULL(IFNULL(d.modificado_en, d.creado_en), '2000-01-01') THEN 'solicitado_contabilidad'
                WHEN d.id_doc IS NULL THEN 'faltante'
                ELSE FN_EstadoVigenciaSsoma(d.fecha_vencimiento) END AS estado,
           sc.solicitado_en,
           IF(d.fecha_vencimiento IS NULL, NULL, DATEDIFF(d.fecha_vencimiento, CURDATE())) AS dias_para_vencer,
           NULLIF(TRIM(CONCAT(IFNULL(us.nombre, ''), ' ', IFNULL(us.apellido, ''))), '') AS actualizado_por,
           IFNULL(d.modificado_en, d.creado_en) AS actualizado_en,
           r.es_sctr
    FROM   ssoma_requisito r
    LEFT JOIN ssoma_doc_tecnico d ON d.id_requisito = r.id_requisito AND d.id_tecnico = p_id_tecnico
    LEFT JOIN usuario us ON us.id_usuario = IFNULL(d.modificado_por, d.creado_por)
    LEFT JOIN (SELECT s.id_requisito, MAX(s.ultimo_envio_en) AS solicitado_en
               FROM   ssoma_solicitud_contabilidad s
               JOIN   ssoma_solicitud_contabilidad_tecnico st ON st.id_solicitud = s.id_solicitud AND st.id_tecnico = p_id_tecnico
               GROUP BY s.id_requisito) sc ON sc.id_requisito = r.id_requisito
    WHERE  r.tipo = 'personal' AND r.eliminado_en IS NULL
      AND  (r.estado = 'activo' OR d.id_doc IS NOT NULL)
    ORDER BY r.area_responsable, FIELD(IF(d.id_doc IS NULL, 'faltante', FN_EstadoVigenciaSsoma(d.fecha_vencimiento)),
                                       'vencido', 'faltante', 'por_vencer', 'vigente'), r.nombre;
END$$

DELIMITER ;
