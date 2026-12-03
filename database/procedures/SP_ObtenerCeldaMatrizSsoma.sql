-- ============================================================
-- SP_ObtenerCeldaMatrizSsoma  (M10 SSOMA · HU-47 Matriz Cliente × Servicio · lectura)
-- Detalle de una celda (cliente + tipo de servicio). Si la celda aún no existe, id_celda = NULL y configurada = 0.
-- Lista los requisitos activos del catálogo + los inactivos que la celda aún tenga marcados, con la marca «marcado».
-- Acción ssoma_catalogo_ver.
-- Resultados: 1 mensaje · 2 cabecera de la celda · 3 requisitos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCeldaMatrizSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCeldaMatrizSsoma(
    IN p_id_usuario       BIGINT,
    IN p_id_cliente       BIGINT,
    IN p_id_tipo_servicio BIGINT
)
proc: BEGIN
    DECLARE v_id_celda BIGINT;
    DECLARE v_tipo     VARCHAR(200);

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la matriz SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM cliente WHERE id_cliente = p_id_cliente AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Cliente no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(ts.String1) INTO v_tipo
    FROM   tabla_maestra ts
    WHERE  ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = p_id_tipo_servicio
      AND  ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1);
    IF v_tipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Tipo de servicio no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(id_celda) INTO v_id_celda
    FROM   ssoma_celda_matriz WHERE id_cliente = p_id_cliente AND id_tipo_servicio = p_id_tipo_servicio;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT v_id_celda AS id_celda, c.id_cliente, c.razon_social, p_id_tipo_servicio AS id_tipo_servicio, v_tipo AS tipo_servicio,
           IFNULL(m.configurada, 0) AS configurada,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS modificado_por,
           IFNULL(m.modificado_en, m.creado_en) AS modificado_en
    FROM   cliente c
    LEFT JOIN ssoma_celda_matriz m ON m.id_celda = v_id_celda
    LEFT JOIN usuario u ON u.id_usuario = IFNULL(m.modificado_por, m.creado_por)
    WHERE  c.id_cliente = p_id_cliente;

    SELECT r.id_requisito, r.nombre, r.tipo, r.area_responsable, r.tiene_vigencia, r.vigencia_meses, r.estado,
           IF(cr.id_requisito IS NULL, 0, 1) AS marcado
    FROM   ssoma_requisito r
    LEFT JOIN ssoma_celda_matriz_requisito cr ON cr.id_requisito = r.id_requisito AND cr.id_celda = v_id_celda
    WHERE  r.eliminado_en IS NULL
      AND  (r.estado = 'activo' OR cr.id_requisito IS NOT NULL)
    ORDER BY FIELD(r.tipo, 'personal', 'proyecto', 'empresa'), r.nombre;
END$$

DELIMITER ;
