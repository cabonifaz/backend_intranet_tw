-- ============================================================
-- SP_ListarTimelineSsomaOs  (M10 SSOMA · HU-71 Línea de tiempo · lectura)
-- Eventos SSOMA de la OS/OM (ssoma_evento, solo inserción), del más reciente al más antiguo.
-- p_tipo (opcional): filtra por tipo de evento. Paginado: p_pagina desde 1; p_tamano 1..500; 0 = todos (para el PDF).
-- Acción ssoma_os_ver.
-- Resultados: 1 mensaje · 2 cabecera (numero, tipo, razon_social, estado_ssoma) · 3 total · 4 eventos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarTimelineSsomaOs;

DELIMITER $$

CREATE PROCEDURE SP_ListarTimelineSsomaOs(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_tipo       VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_pagina     INT,
    IN p_tamano     INT
)
proc: BEGIN
    DECLARE v_tipo   VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tamano INT;
    DECLARE v_offset INT;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la línea de tiempo SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_tipo   = NULLIF(LOWER(TRIM(p_tipo)), '');
    SET v_tamano = IF(IFNULL(p_tamano, 50) <= 0, 1000000, LEAST(p_tamano, 500));
    SET v_offset = (GREATEST(IFNULL(p_pagina, 1), 1) - 1) * v_tamano;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT os.numero, os.tipo, c.razon_social, v.estado_ssoma
    FROM   orden_servicio os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN ssoma_validacion_os v ON v.id_os = os.id_os
    WHERE  os.id_os = p_id_os;

    SELECT COUNT(*) AS total FROM ssoma_evento WHERE id_os = p_id_os AND (v_tipo IS NULL OR tipo = v_tipo);

    SELECT e.id_evento, e.tipo, e.id_usuario, NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario,
           e.registrado_en, CAST(e.payload AS CHAR) AS payload
    FROM   ssoma_evento e
    LEFT JOIN usuario u ON u.id_usuario = e.id_usuario
    WHERE  e.id_os = p_id_os AND (v_tipo IS NULL OR e.tipo = v_tipo)
    ORDER BY e.registrado_en DESC, e.id_evento DESC
    LIMIT v_offset, v_tamano;
END$$

DELIMITER ;
