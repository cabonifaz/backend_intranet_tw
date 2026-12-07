-- ============================================================
-- SP_ListarHistorialTecnicoSsoma  (M10 SSOMA · HU-50 Expediente del Técnico, pestaña Historial · lectura)
-- Todos los eventos del expediente del técnico en una sola lista, del más reciente al más antiguo (últimos 500):
--   doc_subido              primera versión de un documento (ssoma_doc_tecnico_version, version = 1)
--   doc_reemplazado         versión nueva de un documento ya cargado (version > 1; incluye el motivo si se indicó)
--   solicitud_contabilidad  pedido del documento a Contabilidad que incluye al técnico (con el número de envíos)
--   doc_vencido             el documento vigente venció (fecha = día siguiente al vencimiento; sin usuario)
-- id_evento es correlativo dentro de la respuesta (las fuentes son tablas distintas). Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 eventos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarHistorialTecnicoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarHistorialTecnicoSsoma(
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

    SELECT ROW_NUMBER() OVER (ORDER BY x.fecha DESC, x.orden DESC) AS id_evento,
           x.tipo, x.fecha, x.usuario, x.descripcion, x.id_requisito, x.id_doc
    FROM (
        -- Documentos subidos y reemplazados
        SELECT IF(v.version = 1, 'doc_subido', 'doc_reemplazado') AS tipo, v.subido_en AS fecha,
               NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario,
               CONCAT_WS(' · ', r.nombre, v.nombre_archivo, CONCAT('v', v.version), NULLIF(TRIM(v.motivo), '')) AS descripcion,
               d.id_requisito, d.id_doc, v.id_version AS orden
        FROM   ssoma_doc_tecnico d
        JOIN   ssoma_doc_tecnico_version v ON v.id_doc = d.id_doc
        JOIN   ssoma_requisito r ON r.id_requisito = d.id_requisito
        LEFT JOIN usuario u ON u.id_usuario = v.subido_por
        WHERE  d.id_tecnico = p_id_tecnico

        UNION ALL

        -- Solicitudes a Contabilidad
        SELECT 'solicitud_contabilidad', s.registrado_en,
               NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), ''),
               CONCAT('Solicitud a Contabilidad · ', r.nombre, IF(s.n_envios > 1, CONCAT(' · ', s.n_envios, ' envíos'), '')),
               s.id_requisito, d.id_doc, s.id_solicitud
        FROM   ssoma_solicitud_contabilidad_tecnico st
        JOIN   ssoma_solicitud_contabilidad s ON s.id_solicitud = st.id_solicitud
        JOIN   ssoma_requisito r ON r.id_requisito = s.id_requisito
        LEFT JOIN ssoma_doc_tecnico d ON d.id_tecnico = st.id_tecnico AND d.id_requisito = s.id_requisito
        LEFT JOIN usuario u ON u.id_usuario = s.id_usuario
        WHERE  st.id_tecnico = p_id_tecnico

        UNION ALL

        -- Documentos vencidos (versión vigente)
        SELECT 'doc_vencido', TIMESTAMP(DATE_ADD(d.fecha_vencimiento, INTERVAL 1 DAY)), NULL,
               CONCAT(r.nombre, ' · ', d.nombre_archivo, ' · venció el ', DATE_FORMAT(d.fecha_vencimiento, '%d/%m/%Y')),
               d.id_requisito, d.id_doc, 0
        FROM   ssoma_doc_tecnico d
        JOIN   ssoma_requisito r ON r.id_requisito = d.id_requisito
        WHERE  d.id_tecnico = p_id_tecnico AND d.fecha_vencimiento < CURDATE()
    ) x
    ORDER BY x.fecha DESC, x.orden DESC
    LIMIT 500;
END$$

DELIMITER ;
