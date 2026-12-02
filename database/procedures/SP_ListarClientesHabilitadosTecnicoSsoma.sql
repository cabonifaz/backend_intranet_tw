-- ============================================================
-- SP_ListarClientesHabilitadosTecnicoSsoma  (M10 SSOMA · HU-50 «Habilitado para» · lectura)
-- Celdas configuradas de la matriz (cliente activo × tipo de servicio) para las que el técnico tiene documento NO vencido
-- de cada requisito de tipo personal activo que exige la celda. Una celda sin requisitos personales habilita a todos.
-- Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 celdas habilitadas (id_cliente, razon_social, id_tipo_servicio, tipo_servicio, n_requisitos_personal).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarClientesHabilitadosTecnicoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarClientesHabilitadosTecnicoSsoma(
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

    SELECT m.id_cliente, c.razon_social, m.id_tipo_servicio, ts.String1 AS tipo_servicio,
           (SELECT COUNT(*) FROM ssoma_celda_matriz_requisito cr
            JOIN ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'personal' AND r.estado = 'activo' AND r.eliminado_en IS NULL
            WHERE cr.id_celda = m.id_celda) AS n_requisitos_personal
    FROM   ssoma_celda_matriz m
    JOIN   cliente c ON c.id_cliente = m.id_cliente AND c.eliminado_en IS NULL AND c.estado = 'activo'
    LEFT JOIN tabla_maestra ts ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = m.id_tipo_servicio
          AND ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1)
    WHERE  m.configurada = 1
      AND  NOT EXISTS (
               SELECT 1
               FROM   ssoma_celda_matriz_requisito cr
               JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'personal' AND r.estado = 'activo' AND r.eliminado_en IS NULL
               LEFT JOIN ssoma_doc_tecnico d ON d.id_tecnico = p_id_tecnico AND d.id_requisito = r.id_requisito
               WHERE  cr.id_celda = m.id_celda
                 AND  (d.id_doc IS NULL OR d.fecha_vencimiento < CURDATE()))
    ORDER BY c.razon_social, ts.String1;
END$$

DELIMITER ;
