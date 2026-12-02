-- ============================================================
-- SP_ObtenerMatrizSsoma  (M10 SSOMA · HU-47 Matriz Cliente × Servicio · lectura)
-- Grilla completa: columnas = tipos de servicio (TIPO_SERVICIO), filas = clientes activos, celdas con conteo por tipo de requisito.
-- p_busqueda (opcional): filtra clientes por razón social, nombre comercial o RUC.
-- Acción ssoma_catalogo_ver.
-- Resultados: 1 mensaje · 2 tipos de servicio · 3 clientes · 4 celdas existentes (las que no vienen = sin configurar).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerMatrizSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerMatrizSsoma(
    IN p_id_usuario BIGINT,
    IN p_busqueda   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_q VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la matriz SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_q = NULLIF(TRIM(p_busqueda), '');

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT ts.Num1 AS id_tipo_servicio, ts.String1 AS nombre
    FROM   tabla_maestra ts
    WHERE  ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1
      AND  ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1)
    ORDER BY ts.Num1;

    SELECT c.id_cliente, c.razon_social, c.nombre_comercial, c.ruc,
           (SELECT COUNT(*) FROM ssoma_celda_matriz m WHERE m.id_cliente = c.id_cliente AND m.configurada = 1) AS n_celdas_configuradas
    FROM   cliente c
    WHERE  c.eliminado_en IS NULL AND c.estado = 'activo'
      AND  (v_q IS NULL OR c.razon_social LIKE CONCAT('%', v_q, '%') OR c.nombre_comercial LIKE CONCAT('%', v_q, '%') OR c.ruc LIKE CONCAT(v_q, '%'))
    ORDER BY c.razon_social;

    SELECT m.id_celda, m.id_cliente, m.id_tipo_servicio, m.configurada,
           COUNT(r.id_requisito)                                   AS n_requisitos,
           SUM(r.tipo = 'personal')                                AS n_personal,
           SUM(r.tipo = 'proyecto')                                AS n_proyecto,
           SUM(r.tipo = 'empresa')                                 AS n_empresa,
           m.modificado_en
    FROM   ssoma_celda_matriz m
    JOIN   cliente c ON c.id_cliente = m.id_cliente AND c.eliminado_en IS NULL AND c.estado = 'activo'
    LEFT JOIN ssoma_celda_matriz_requisito cr ON cr.id_celda = m.id_celda
    LEFT JOIN ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.eliminado_en IS NULL
    WHERE  (v_q IS NULL OR c.razon_social LIKE CONCAT('%', v_q, '%') OR c.nombre_comercial LIKE CONCAT('%', v_q, '%') OR c.ruc LIKE CONCAT(v_q, '%'))
    GROUP BY m.id_celda, m.id_cliente, m.id_tipo_servicio, m.configurada, m.modificado_en;
END$$

DELIMITER ;
