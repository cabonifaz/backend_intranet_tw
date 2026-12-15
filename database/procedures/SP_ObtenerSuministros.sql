-- HU-86 (p_excluir_servicios: selector de Equipos del cliente) — Listado maestro paginado de suministros
-- Observaciones 31/10: + procedimientos técnicos (primero y segundo) para la descripción del ítem en la propuesta.
-- #4 reunión 14/12: p_id_area / p_id_requerimiento (opcionales) filtran los suministros de clase servicio por el área a derivar.
DROP PROCEDURE IF EXISTS SP_ObtenerSuministros;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerSuministros(
    IN p_busqueda           VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_clase              VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo               VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_estado             VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_solo_en_propuestas TINYINT,
    IN p_pagina             INT,
    IN p_por_pagina         INT,
    IN p_excluir_servicios  TINYINT,
    IN p_id_area            INT,
    IN p_id_requerimiento   BIGINT
)
BEGIN
    DECLARE v_por_pagina INT;
    DECLARE v_offset     INT;
    DECLARE v_area       VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    SET v_por_pagina = IF(p_por_pagina IS NULL OR p_por_pagina < 1, 10, p_por_pagina);
    SET v_offset     = (GREATEST(IFNULL(p_pagina, 1), 1) - 1) * v_por_pagina;

    -- #4 reunión 14/12: área a derivar (catálogo 64) enviada o la de la RQ. Comercial → solo servicios con aplica_servicio;
    -- Metrología → solo con aplica_metrologia (un suministro con ambos flags sale en las dos). Otra área o sin área: sin filtro.
    SELECT a.String2 INTO v_area
    FROM tabla_maestra a
    WHERE a.IdMaestro = 64 AND a.IdEmpresa = 1
      AND a.Num1 = COALESCE(NULLIF(p_id_area, 0),
                            (SELECT r.id_area FROM requerimiento r WHERE r.id_requerimiento = IFNULL(p_id_requerimiento, 0)))
    LIMIT 1;

    -- 1. Header
    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Datos paginados
    SELECT
        ci.id_suministro                               AS id_suministro,
        ci.codigo,
        ci.clase,
        COALESCE(t_cla.String1, ci.clase)                 AS clase_label,
        ci.tipo,
        COALESCE(t_tip.String1, ci.tipo)                  AS tipo_label,
        ci.subtipo,
        COALESCE(t_sub.String1, ci.subtipo)               AS subtipo_label,
        ci.descripcion,
        ci.marca,
        ci.modelo,
        ci.cta_contable,
        ci.procedencia,
        COALESCE(t_pro.String1, ci.procedencia)           AS procedencia_label,
        CASE ci.estado
            WHEN 'activo'   THEN 'Activo'
            WHEN 'inactivo' THEN 'Inactivo'
            WHEN 'borrador' THEN 'Borrador'
            ELSE ci.estado
        END                                               AS estado,
        IF(ci.estado = 'activo', 1, 0)                    AS es_activo_en_catalogo,
        ci.usar_en_propuestas,
        ci.id_primer_procedimiento,
        -- id_*_procedimiento guarda el CÓDIGO del maestro de procedimientos (procedimiento_metrologico, HU-87).
        -- primer/segundo_procedimiento = resumen "CÓDIGO · Norma · vN · Año · Descripción · Autor: X" + columnas sueltas
        COALESCE(CONCAT_WS(' · ', p1.codigo, NULLIF(TRIM(p1.norma_base), ''),
                           IF(p1.version IS NULL, NULL, CONCAT('v', p1.version)), p1.anio,
                           NULLIF(TRIM(LEFT(p1.descripcion, 120)), ''),
                           IF(NULLIF(TRIM(p1.autor_norma), '') IS NULL, NULL, CONCAT('Autor: ', TRIM(p1.autor_norma)))),
                 NULLIF(TRIM(ci.id_primer_procedimiento), ''))                AS primer_procedimiento,
        p1.norma_base AS p1_norma, p1.version AS p1_version, p1.anio AS p1_anio, p1.autor_norma AS p1_autor,
        LEFT(p1.descripcion, 300) AS p1_descripcion,
        ci.id_segundo_procedimiento,
        COALESCE(CONCAT_WS(' · ', p2.codigo, NULLIF(TRIM(p2.norma_base), ''),
                           IF(p2.version IS NULL, NULL, CONCAT('v', p2.version)), p2.anio,
                           NULLIF(TRIM(LEFT(p2.descripcion, 120)), ''),
                           IF(NULLIF(TRIM(p2.autor_norma), '') IS NULL, NULL, CONCAT('Autor: ', TRIM(p2.autor_norma)))),
                 NULLIF(TRIM(ci.id_segundo_procedimiento), ''))               AS segundo_procedimiento,
        p2.norma_base AS p2_norma, p2.version AS p2_version, p2.anio AS p2_anio, p2.autor_norma AS p2_autor,
        LEFT(p2.descripcion, 300) AS p2_descripcion
    FROM suministros ci
    LEFT JOIN procedimiento_metrologico p1 ON p1.id_procedimiento =
              (SELECT MAX(x.id_procedimiento) FROM procedimiento_metrologico x
                WHERE x.codigo = ci.id_primer_procedimiento AND x.SoftDelete = 0)
    LEFT JOIN procedimiento_metrologico p2 ON p2.id_procedimiento =
              (SELECT MAX(x.id_procedimiento) FROM procedimiento_metrologico x
                WHERE x.codigo = ci.id_segundo_procedimiento AND x.SoftDelete = 0)
    LEFT JOIN tabla_maestra t_cla ON t_cla.IdMaestro = 71 AND t_cla.IdEmpresa = 1 AND t_cla.String2 = ci.clase
    LEFT JOIN tabla_maestra t_tip ON t_tip.IdMaestro = 72 AND t_tip.IdEmpresa = 1 AND t_tip.String2 = ci.tipo
    LEFT JOIN tabla_maestra t_sub ON t_sub.IdMaestro = 73 AND t_sub.IdEmpresa = 1 AND t_sub.String2 = ci.subtipo
    LEFT JOIN tabla_maestra t_pro ON t_pro.IdMaestro = 74 AND t_pro.IdEmpresa = 1 AND t_pro.String2 = ci.procedencia
    WHERE ci.eliminado_en IS NULL
      AND (p_clase  IS NULL OR p_clase  = '' OR ci.clase = p_clase)
      AND (p_tipo   IS NULL OR p_tipo   = '' OR ci.tipo  = p_tipo)
      AND (p_estado IS NULL OR p_estado = '' OR ci.estado = LOWER(p_estado))
      AND (IFNULL(p_solo_en_propuestas, 0) = 0 OR ci.usar_en_propuestas = 1)
      AND (IFNULL(p_excluir_servicios, 0) = 0 OR ci.clase <> 'servicio')
      AND (ci.clase <> 'servicio' OR IFNULL(v_area, '') NOT IN ('comercial', 'metrologia')
           OR (v_area = 'comercial'  AND IFNULL(ci.aplica_servicio, 0) = 1)
           OR (v_area = 'metrologia' AND IFNULL(ci.aplica_metrologia, 0) = 1))
      AND (
          p_busqueda IS NULL OR p_busqueda = ''
          OR ci.descripcion        LIKE CONCAT('%', p_busqueda, '%')
          OR ci.descripcion_manual LIKE CONCAT('%', p_busqueda, '%')
          OR ci.marca              LIKE CONCAT('%', p_busqueda, '%')
          OR ci.modelo             LIKE CONCAT('%', p_busqueda, '%')
          OR ci.codigo             LIKE CONCAT('%', p_busqueda, '%')
          OR CAST(ci.id_suministro AS CHAR) = p_busqueda
      )
    ORDER BY ci.id_suministro DESC
    LIMIT v_por_pagina OFFSET v_offset;

    -- 3. Total sin paginar
    SELECT COUNT(*) AS total
    FROM suministros ci
    WHERE ci.eliminado_en IS NULL
      AND (p_clase  IS NULL OR p_clase  = '' OR ci.clase = p_clase)
      AND (p_tipo   IS NULL OR p_tipo   = '' OR ci.tipo  = p_tipo)
      AND (p_estado IS NULL OR p_estado = '' OR ci.estado = LOWER(p_estado))
      AND (IFNULL(p_solo_en_propuestas, 0) = 0 OR ci.usar_en_propuestas = 1)
      AND (IFNULL(p_excluir_servicios, 0) = 0 OR ci.clase <> 'servicio')
      AND (ci.clase <> 'servicio' OR IFNULL(v_area, '') NOT IN ('comercial', 'metrologia')
           OR (v_area = 'comercial'  AND IFNULL(ci.aplica_servicio, 0) = 1)
           OR (v_area = 'metrologia' AND IFNULL(ci.aplica_metrologia, 0) = 1))
      AND (
          p_busqueda IS NULL OR p_busqueda = ''
          OR ci.descripcion        LIKE CONCAT('%', p_busqueda, '%')
          OR ci.descripcion_manual LIKE CONCAT('%', p_busqueda, '%')
          OR ci.marca              LIKE CONCAT('%', p_busqueda, '%')
          OR ci.modelo             LIKE CONCAT('%', p_busqueda, '%')
          OR ci.codigo             LIKE CONCAT('%', p_busqueda, '%')
          OR CAST(ci.id_suministro AS CHAR) = p_busqueda
      );
END$$

DELIMITER ;
