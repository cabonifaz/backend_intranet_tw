-- ============================================================
-- SP_ListarSctrSsoma  (#4487 M10 SSOMA · Pólizas SCTR · lectura)
-- Filtros opcionales: estado (vigente · por_vencer · vencida · anulada), proveedor (exacto), técnico (vinculado hoy),
--   texto (proveedor, N° de póliza o nombre de un técnico vinculado). Paginado (p_tamano 0 = sin paginar).
-- estado se calcula: anulada si se anuló; si no, con fecha_fin (FN_EstadoVigenciaSsoma: vencido → vencida).
-- Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 total · 3 pólizas · 4 proveedores registrados (para el combo del filtro).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarSctrSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarSctrSsoma(
    IN p_id_usuario BIGINT,
    IN p_estado     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_proveedor  VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_tecnico BIGINT,
    IN p_busqueda   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_pagina     INT,
    IN p_tamano     INT
)
proc: BEGIN
    DECLARE v_estado    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_proveedor VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_q         VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tamano    INT;
    DECLARE v_offset    INT;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las pólizas SCTR.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_estado    = NULLIF(LOWER(TRIM(IFNULL(p_estado, ''))), '');
    SET v_proveedor = NULLIF(TRIM(IFNULL(p_proveedor, '')), '');
    SET v_q         = NULLIF(TRIM(IFNULL(p_busqueda, '')), '');
    SET v_tamano    = IF(IFNULL(p_tamano, 0) <= 0, 100000, LEAST(p_tamano, 500));
    SET v_offset    = (GREATEST(IFNULL(p_pagina, 1), 1) - 1) * v_tamano;

    IF v_estado IS NOT NULL AND v_estado NOT IN ('vigente', 'por_vencer', 'vencida', 'anulada') THEN
        SELECT 1 AS IdTipoMensaje, 'Estado no válido: use vigente, por_vencer, vencida o anulada.' AS Mensaje; LEAVE proc;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_lista;
    CREATE TEMPORARY TABLE tmp_sctr_lista (
        id_sctr BIGINT      NOT NULL,
        estado  VARCHAR(20) NOT NULL,
        PRIMARY KEY (id_sctr)
    );

    INSERT INTO tmp_sctr_lista (id_sctr, estado)
    SELECT x.id_sctr, x.estado
    FROM (
        SELECT s.id_sctr,
               CASE WHEN s.anulada = 1 THEN 'anulada'
                    WHEN FN_EstadoVigenciaSsoma(s.fecha_fin) = 'vencido' THEN 'vencida'
                    ELSE FN_EstadoVigenciaSsoma(s.fecha_fin) END AS estado
        FROM   ssoma_sctr s
        WHERE  (v_proveedor IS NULL OR s.proveedor = v_proveedor)
          AND  (IFNULL(p_id_tecnico, 0) = 0 OR EXISTS (SELECT 1 FROM ssoma_sctr_tecnico v
                                                       WHERE v.id_sctr = s.id_sctr AND v.id_tecnico = p_id_tecnico AND v.desvinculado_en IS NULL))
          AND  (v_q IS NULL OR s.proveedor LIKE CONCAT('%', v_q, '%') OR s.numero_poliza LIKE CONCAT('%', v_q, '%')
                OR EXISTS (SELECT 1 FROM ssoma_sctr_tecnico v JOIN usuario u ON u.id_usuario = v.id_tecnico
                           WHERE v.id_sctr = s.id_sctr AND v.desvinculado_en IS NULL
                             AND CONCAT(u.nombre, ' ', u.apellido) LIKE CONCAT('%', v_q, '%')))
    ) x
    WHERE v_estado IS NULL OR x.estado = v_estado;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT COUNT(*) AS total FROM tmp_sctr_lista;

    SELECT s.id_sctr, s.proveedor, s.numero_poliza, s.fecha_inicio, s.fecha_fin, l.estado,
           DATEDIFF(s.fecha_fin, CURDATE()) AS dias_para_vencer,
           (SELECT COUNT(*) FROM ssoma_sctr_tecnico v WHERE v.id_sctr = s.id_sctr AND v.desvinculado_en IS NULL) AS n_tecnicos,
           s.nombre_archivo, s.tipo_contenido, s.tamano_bytes, s.observaciones, s.motivo_anulacion, s.anulado_en,
           NULLIF(TRIM(CONCAT(IFNULL(uc.nombre, ''), ' ', IFNULL(uc.apellido, ''))), '') AS creado_por, s.creado_en,
           NULLIF(TRIM(CONCAT(IFNULL(um.nombre, ''), ' ', IFNULL(um.apellido, ''))), '') AS modificado_por, s.modificado_en
    FROM   tmp_sctr_lista l
    JOIN   ssoma_sctr s ON s.id_sctr = l.id_sctr
    LEFT JOIN usuario uc ON uc.id_usuario = s.creado_por
    LEFT JOIN usuario um ON um.id_usuario = s.modificado_por
    ORDER BY FIELD(l.estado, 'vencida', 'por_vencer', 'vigente', 'anulada'), s.fecha_fin, s.id_sctr DESC
    LIMIT v_offset, v_tamano;

    SELECT DISTINCT proveedor FROM ssoma_sctr ORDER BY proveedor;

    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_lista;
END$$

DELIMITER ;
