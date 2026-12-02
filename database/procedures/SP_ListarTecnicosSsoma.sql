-- ============================================================
-- SP_ListarTecnicosSsoma  (M10 SSOMA · HU-50 Expediente del Técnico · lectura)
-- Técnicos activos (área servicio_tecnico o metrologia, sin jefes ni asistentes: mismo criterio que la Programación)
-- con el conteo de sus documentos contra los requisitos de tipo personal activos del catálogo.
--   n_requeridos = requisitos personales activos · n_vigentes / n_por_vencer / n_vencidos / n_faltantes
--   estado_global: completo (todos vigentes) · por_vencer (sin vencidos ni faltantes, alguno por vencer) · incompleto
-- Filtros: p_estado (completo | por_vencer | incompleto), p_busqueda (nombre, documento o cargo). Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 técnicos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarTecnicosSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarTecnicosSsoma(
    IN p_id_usuario BIGINT,
    IN p_estado     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_q      VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los expedientes SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_q      = NULLIF(TRIM(p_busqueda), '');
    SET v_estado = NULLIF(LOWER(TRIM(p_estado)), '');
    IF v_estado IS NOT NULL AND v_estado NOT IN ('completo', 'por_vencer', 'incompleto') THEN
        SELECT 1 AS IdTipoMensaje, 'Estado no válido: use completo, por_vencer o incompleto.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT x.*,
           CASE WHEN x.n_vencidos + x.n_faltantes > 0 THEN 'incompleto'
                WHEN x.n_por_vencer > 0              THEN 'por_vencer'
                ELSE 'completo' END AS estado_global
    FROM (
        SELECT u.id_usuario AS id_tecnico,
               TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS nombre,
               u.numero_documento, u.correo, u.area,
               COALESCE(c.String1, u.cargo) AS cargo,
               COUNT(r.id_requisito)                                                            AS n_requeridos,
               IFNULL(SUM(d.id_doc IS NOT NULL AND FN_EstadoVigenciaSsoma(d.fecha_vencimiento) = 'vigente'), 0)    AS n_vigentes,
               IFNULL(SUM(d.id_doc IS NOT NULL AND FN_EstadoVigenciaSsoma(d.fecha_vencimiento) = 'por_vencer'), 0) AS n_por_vencer,
               IFNULL(SUM(d.id_doc IS NOT NULL AND FN_EstadoVigenciaSsoma(d.fecha_vencimiento) = 'vencido'), 0)    AS n_vencidos,
               IFNULL(SUM(r.id_requisito IS NOT NULL AND d.id_doc IS NULL), 0)                                     AS n_faltantes,
               MIN(IF(d.fecha_vencimiento >= CURDATE(), d.fecha_vencimiento, NULL))                                AS proximo_vencimiento
        FROM   usuario u
        LEFT JOIN tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
        LEFT JOIN ssoma_requisito r ON r.tipo = 'personal' AND r.estado = 'activo' AND r.eliminado_en IS NULL
        LEFT JOIN ssoma_doc_tecnico d ON d.id_tecnico = u.id_usuario AND d.id_requisito = r.id_requisito
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo'
          AND  u.area IN ('servicio_tecnico', 'metrologia')
          AND  (u.cargo IS NULL OR (u.cargo NOT LIKE 'jefe\_%' AND u.cargo NOT LIKE 'asistente\_%'))
          AND  (v_q IS NULL OR CONCAT(u.nombre, ' ', u.apellido) LIKE CONCAT('%', v_q, '%')
                            OR u.numero_documento LIKE CONCAT(v_q, '%')
                            OR c.String1 LIKE CONCAT('%', v_q, '%'))
        GROUP BY u.id_usuario, u.nombre, u.apellido, u.numero_documento, u.correo, u.area, c.String1, u.cargo
    ) x
    HAVING v_estado IS NULL OR estado_global = v_estado
    ORDER BY FIELD(estado_global, 'incompleto', 'por_vencer', 'completo'), x.nombre;
END$$

DELIMITER ;
