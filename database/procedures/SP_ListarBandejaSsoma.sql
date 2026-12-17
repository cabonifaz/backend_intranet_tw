-- ============================================================
-- SP_ListarBandejaSsoma  (M10 SSOMA · HU-48 Bandeja SSOMA · lectura)
-- OS/OM con registro SSOMA que siguen activas (no anuladas ni eliminadas).
-- Filtros (opcionales): p_estado (estado SSOMA), p_id_cliente, p_id_tipo_servicio, p_solo_mias (asignadas al usuario),
--   p_alerta: sin_matriz | sin_tipo_servicio | sin_asignar, p_busqueda (número de OS/OM o cliente). Paginado (p_pagina desde 1;
--   p_tamano 1..500; 0 = sin paginar, para exportar).
-- KPIs: sobre todas las OS de la bandeja (sin filtros). Acción ssoma_os_ver.
--   habilitadas_hoy (07/12/2026): OS que HOY pasaron a habilitada_ssoma o habilitada_con_excepcion (evento con estadoNuevo).
-- Filas · fecha_tentativa y tecnicos_tentativos (14/12/2026): la pre-asignación de Operaciones que SSOMA valida.
-- Filas · requisitos_faltantes (07/12/2026): requisitos de la celda sin cumplir, contados uno a uno con las mismas reglas
--   del detalle de la ficha (SP_ObtenerFichaSsomaOs, columna cumple). Sin matriz configurada = 0 (lo marca sin_matriz).
-- Resultados: 1 mensaje · 2 KPIs · 3 total filtrado · 4 filas.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarBandejaSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarBandejaSsoma(
    IN p_id_usuario       BIGINT,
    IN p_estado           VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_cliente       BIGINT,
    IN p_id_tipo_servicio BIGINT,
    IN p_solo_mias        TINYINT,
    IN p_alerta           VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda         VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_pagina           INT,
    IN p_tamano           INT
)
proc: BEGIN
    DECLARE v_estado VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_alerta VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_q      VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tamano INT;
    DECLARE v_offset INT;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la bandeja SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_estado = NULLIF(LOWER(TRIM(p_estado)), '');
    SET v_alerta = NULLIF(LOWER(TRIM(p_alerta)), '');
    SET v_q      = NULLIF(TRIM(p_busqueda), '');
    IF v_estado IS NOT NULL AND v_estado NOT IN ('pendiente_ssoma', 'habilitada_ssoma', 'habilitada_con_excepcion', 'enviada_cliente', 'aceptada_cliente') THEN
        SELECT 1 AS IdTipoMensaje, 'Estado SSOMA no válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_alerta IS NOT NULL AND v_alerta NOT IN ('sin_matriz', 'sin_tipo_servicio', 'sin_asignar') THEN
        SELECT 1 AS IdTipoMensaje, 'Alerta no válida: use sin_matriz, sin_tipo_servicio o sin_asignar.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_tamano = IF(IFNULL(p_tamano, 20) <= 0, 1000000, LEAST(p_tamano, 500));
    SET v_offset = (GREATEST(IFNULL(p_pagina, 1), 1) - 1) * v_tamano;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    -- KPIs
    SELECT COUNT(*)                                          AS total,
           IFNULL(SUM(v.estado_ssoma = 'pendiente_ssoma'), 0)          AS pendiente_ssoma,
           IFNULL(SUM(v.estado_ssoma = 'habilitada_ssoma'), 0)         AS habilitada_ssoma,
           IFNULL(SUM(v.estado_ssoma = 'habilitada_con_excepcion'), 0) AS habilitada_con_excepcion,
           IFNULL(SUM(v.estado_ssoma = 'enviada_cliente'), 0)          AS enviada_cliente,
           IFNULL(SUM(v.estado_ssoma = 'aceptada_cliente'), 0)         AS aceptada_cliente,
           IFNULL(SUM(v.sin_matriz = 1 AND os.id_tipo_servicio IS NOT NULL), 0) AS sin_matriz,
           IFNULL(SUM(os.id_tipo_servicio IS NULL), 0)                 AS sin_tipo_servicio,
           IFNULL(SUM(v.id_usuario_asignado IS NULL), 0)               AS sin_asignar,
           IFNULL(SUM(v.id_usuario_asignado = p_id_usuario), 0)        AS mias,
           IFNULL(SUM(EXISTS (SELECT 1 FROM ssoma_evento e
                              WHERE  e.id_os = v.id_os AND e.registrado_en >= CURDATE()
                                AND  JSON_UNQUOTE(JSON_EXTRACT(e.payload, '$.estadoNuevo')) IN ('habilitada_ssoma', 'habilitada_con_excepcion'))), 0)
                                                                       AS habilitadas_hoy
    FROM   ssoma_validacion_os v
    JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada';

    -- Total filtrado
    SELECT COUNT(*) AS total
    FROM   ssoma_validacion_os v
    JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    WHERE  (v_estado IS NULL OR v.estado_ssoma = v_estado)
      AND  (IFNULL(p_id_cliente, 0) = 0 OR os.id_cliente = p_id_cliente)
      AND  (IFNULL(p_id_tipo_servicio, 0) = 0 OR os.id_tipo_servicio = p_id_tipo_servicio)
      AND  (IFNULL(p_solo_mias, 0) = 0 OR v.id_usuario_asignado = p_id_usuario)
      AND  (v_alerta IS NULL
            OR (v_alerta = 'sin_matriz'        AND v.sin_matriz = 1 AND os.id_tipo_servicio IS NOT NULL)
            OR (v_alerta = 'sin_tipo_servicio' AND os.id_tipo_servicio IS NULL)
            OR (v_alerta = 'sin_asignar'       AND v.id_usuario_asignado IS NULL))
      AND  (v_q IS NULL OR os.numero LIKE CONCAT('%', v_q, '%') OR c.razon_social LIKE CONCAT('%', v_q, '%'));

    -- Filas
    SELECT os.id_os, os.numero, os.tipo, os.estado AS estado_os, os.fecha_emision, os.fecha_programada_desde, os.fecha_programada_hasta,
           os.id_cliente, c.razon_social, os.id_tipo_servicio, ts.String1 AS tipo_servicio,
           v.estado_ssoma, v.sin_matriz, v.personal_ok, v.proyecto_ok, v.empresa_ok, v.n_tecnicos_habilitados,
           IF(v.id_homologacion IS NULL, 0, 1) AS con_homologacion,
           v.id_usuario_asignado, NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario_asignado,
           IFNULL(v.actualizado_en, v.creado_en) AS estado_desde,
           DATEDIFF(NOW(), IFNULL(v.actualizado_en, v.creado_en)) AS dias_en_estado,
           (SELECT COUNT(*)
            FROM   ssoma_celda_matriz cm
            JOIN   ssoma_celda_matriz_requisito cr ON cr.id_celda = cm.id_celda
            JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.estado = 'activo' AND r.eliminado_en IS NULL
            WHERE  cm.id_cliente = os.id_cliente AND cm.id_tipo_servicio = os.id_tipo_servicio AND cm.configurada = 1
              AND  CASE r.tipo
                       WHEN 'personal' THEN NOT EXISTS (
                                SELECT 1 FROM ssoma_doc_tecnico d
                                JOIN   usuario ut ON ut.id_usuario = d.id_tecnico AND ut.eliminado_en IS NULL AND ut.estado = 'activo'
                                                 AND ut.area IN ('servicio_tecnico', 'metrologia')
                                WHERE  d.id_requisito = r.id_requisito AND (d.fecha_vencimiento IS NULL OR d.fecha_vencimiento >= CURDATE()))
                       WHEN 'proyecto' THEN v.id_homologacion IS NULL AND NOT EXISTS (
                                SELECT 1 FROM ssoma_doc_proyecto_os dp
                                WHERE  dp.id_os = os.id_os AND dp.id_requisito = r.id_requisito AND dp.vigente = 1 AND dp.observado_cliente = 0)
                       ELSE NOT EXISTS (
                                SELECT 1 FROM ssoma_doc_tw tw
                                WHERE  tw.id_requisito = r.id_requisito AND (tw.fecha_vencimiento IS NULL OR tw.fecha_vencimiento >= CURDATE()))
                   END) AS requisitos_faltantes,
           -- Flujo 14/12/2026: técnicos tentativos y fecha tentativa que pre-asignó Operaciones (los que SSOMA habilita)
           pa.fecha_tentativa,
           (SELECT GROUP_CONCAT(TRIM(CONCAT(ux.nombre, ' ', ux.apellido)) ORDER BY (pt.rol = 'principal') DESC, ux.nombre SEPARATOR ', ')
            FROM os_preasignacion_tecnico pt JOIN usuario ux ON ux.id_usuario = pt.id_usuario
            WHERE pt.id_preasignacion = pa.id_preasignacion AND pt.eliminado_en IS NULL) AS tecnicos_tentativos
    FROM   ssoma_validacion_os v
    LEFT JOIN os_preasignacion pa ON pa.id_preasignacion = (SELECT MAX(p2.id_preasignacion) FROM os_preasignacion p2
                                                            WHERE p2.id_os = v.id_os AND p2.estado = 'vigente' AND p2.eliminado_en IS NULL)
    JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN tabla_maestra ts ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = os.id_tipo_servicio
          AND ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1)
    LEFT JOIN usuario u ON u.id_usuario = v.id_usuario_asignado
    WHERE  (v_estado IS NULL OR v.estado_ssoma = v_estado)
      AND  (IFNULL(p_id_cliente, 0) = 0 OR os.id_cliente = p_id_cliente)
      AND  (IFNULL(p_id_tipo_servicio, 0) = 0 OR os.id_tipo_servicio = p_id_tipo_servicio)
      AND  (IFNULL(p_solo_mias, 0) = 0 OR v.id_usuario_asignado = p_id_usuario)
      AND  (v_alerta IS NULL
            OR (v_alerta = 'sin_matriz'        AND v.sin_matriz = 1 AND os.id_tipo_servicio IS NOT NULL)
            OR (v_alerta = 'sin_tipo_servicio' AND os.id_tipo_servicio IS NULL)
            OR (v_alerta = 'sin_asignar'       AND v.id_usuario_asignado IS NULL))
      AND  (v_q IS NULL OR os.numero LIKE CONCAT('%', v_q, '%') OR c.razon_social LIKE CONCAT('%', v_q, '%'))
    ORDER BY FIELD(v.estado_ssoma, 'pendiente_ssoma', 'enviada_cliente', 'habilitada_ssoma', 'habilitada_con_excepcion', 'aceptada_cliente'),
             os.fecha_programada_desde IS NULL, os.fecha_programada_desde, os.id_os
    LIMIT v_offset, v_tamano;
END$$

DELIMITER ;
