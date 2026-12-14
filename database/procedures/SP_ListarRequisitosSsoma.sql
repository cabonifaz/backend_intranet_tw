-- ============================================================
-- SP_ListarRequisitosSsoma  (M10 SSOMA · HU-46 Catálogo de requisitos · solo lectura)
-- Filtros opcionales: tipo (personal | proyecto | empresa), área (ssoma | contabilidad), estado (activo | inactivo) y texto (nombre o descripción).
-- Sin paginar: el catálogo es corto. Acción ssoma_catalogo_ver.
-- Resultados: 1 mensaje · 2 requisitos (id_requisito, nombre, tipo, area_responsable, tiene_vigencia, vigencia_meses, descripcion, estado,
--   n_celdas (celdas de la matriz que lo exigen), en_uso, creado_por, creado_en, modificado_por, modificado_en)
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarRequisitosSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarRequisitosSsoma(
    IN p_id_usuario BIGINT,
    IN p_tipo       VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_area       VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_estado     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_q VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver el catálogo de requisitos SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_q = NULLIF(TRIM(IFNULL(p_busqueda, '')), '');

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT r.id_requisito, r.nombre, r.tipo, r.area_responsable, r.tiene_vigencia, r.vigencia_meses, r.descripcion, r.estado,
           IFNULL(u.n, 0) AS n_celdas, IF(IFNULL(u.n, 0) > 0, 1, 0) AS en_uso,
           NULLIF(TRIM(CONCAT(IFNULL(uc.nombre, ''), ' ', IFNULL(uc.apellido, ''))), '') AS creado_por, r.creado_en,
           NULLIF(TRIM(CONCAT(IFNULL(um.nombre, ''), ' ', IFNULL(um.apellido, ''))), '') AS modificado_por, r.modificado_en,
           r.es_sctr
    FROM ssoma_requisito r
    LEFT JOIN (SELECT id_requisito, COUNT(*) AS n FROM ssoma_celda_matriz_requisito GROUP BY id_requisito) u ON u.id_requisito = r.id_requisito
    LEFT JOIN usuario uc ON uc.id_usuario = r.creado_por
    LEFT JOIN usuario um ON um.id_usuario = r.modificado_por
    WHERE r.eliminado_en IS NULL
      AND (NULLIF(TRIM(IFNULL(p_tipo, '')), '')   IS NULL OR r.tipo             = TRIM(p_tipo))
      AND (NULLIF(TRIM(IFNULL(p_area, '')), '')   IS NULL OR r.area_responsable = TRIM(p_area))
      AND (NULLIF(TRIM(IFNULL(p_estado, '')), '') IS NULL OR r.estado           = TRIM(p_estado))
      AND (v_q IS NULL OR r.nombre LIKE CONCAT('%', v_q, '%') OR r.descripcion LIKE CONCAT('%', v_q, '%'))
    ORDER BY FIELD(r.tipo, 'personal', 'proyecto', 'empresa'), r.estado, r.nombre;
END$$

DELIMITER ;
