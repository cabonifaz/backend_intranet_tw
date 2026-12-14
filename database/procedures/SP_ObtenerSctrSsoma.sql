-- ============================================================
-- SP_ObtenerSctrSsoma  (#4487 M10 SSOMA · Pólizas SCTR · lectura)
-- Ficha de la póliza + técnicos (los vinculados hoy primero; vigente = 0 son los desvinculados, que quedan como histórico).
-- Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 cabecera · 3 técnicos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerSctrSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerSctrSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_sctr    BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las pólizas SCTR.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ssoma_sctr WHERE id_sctr = p_id_sctr) THEN
        SELECT 1 AS IdTipoMensaje, 'Póliza SCTR no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT s.id_sctr, s.proveedor, s.numero_poliza, s.fecha_inicio, s.fecha_fin,
           CASE WHEN s.anulada = 1 THEN 'anulada'
                WHEN FN_EstadoVigenciaSsoma(s.fecha_fin) = 'vencido' THEN 'vencida'
                ELSE FN_EstadoVigenciaSsoma(s.fecha_fin) END AS estado,
           DATEDIFF(s.fecha_fin, CURDATE()) AS dias_para_vencer,
           (SELECT COUNT(*) FROM ssoma_sctr_tecnico v WHERE v.id_sctr = s.id_sctr AND v.desvinculado_en IS NULL) AS n_tecnicos,
           s.nombre_archivo, s.tipo_contenido, s.tamano_bytes, s.observaciones, s.motivo_anulacion,
           NULLIF(TRIM(CONCAT(IFNULL(ua.nombre, ''), ' ', IFNULL(ua.apellido, ''))), '') AS anulado_por, s.anulado_en,
           NULLIF(TRIM(CONCAT(IFNULL(uc.nombre, ''), ' ', IFNULL(uc.apellido, ''))), '') AS creado_por, s.creado_en,
           NULLIF(TRIM(CONCAT(IFNULL(um.nombre, ''), ' ', IFNULL(um.apellido, ''))), '') AS modificado_por, s.modificado_en
    FROM   ssoma_sctr s
    LEFT JOIN usuario ua ON ua.id_usuario = s.anulado_por
    LEFT JOIN usuario uc ON uc.id_usuario = s.creado_por
    LEFT JOIN usuario um ON um.id_usuario = s.modificado_por
    WHERE  s.id_sctr = p_id_sctr;

    SELECT v.id_vinculo, v.id_tecnico, TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) AS nombre,
           u.numero_documento, u.area, COALESCE(c.String1, u.cargo) AS cargo, u.estado AS estado_usuario,
           IF(v.desvinculado_en IS NULL, 1, 0) AS vigente,
           v.vinculado_en, NULLIF(TRIM(CONCAT(IFNULL(uv.nombre, ''), ' ', IFNULL(uv.apellido, ''))), '') AS vinculado_por,
           v.desvinculado_en, NULLIF(TRIM(CONCAT(IFNULL(ud.nombre, ''), ' ', IFNULL(ud.apellido, ''))), '') AS desvinculado_por
    FROM   ssoma_sctr_tecnico v
    LEFT JOIN usuario u  ON u.id_usuario  = v.id_tecnico
    LEFT JOIN tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
    LEFT JOIN usuario uv ON uv.id_usuario = v.vinculado_por
    LEFT JOIN usuario ud ON ud.id_usuario = v.desvinculado_por
    WHERE  v.id_sctr = p_id_sctr
    ORDER BY (v.desvinculado_en IS NULL) DESC, u.nombre, u.apellido, v.id_vinculo DESC;
END$$

DELIMITER ;
